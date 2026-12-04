import Foundation
import Testing
@testable import GymWatchLink

/// The file the watch writes while a workout runs, read back the way the phone's export reads it.
@Suite struct MotionFileSinkTests {
    static let start = Date(timeIntervalSince1970: 1_796_000_000)

    final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    static func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).fnmo")
    }

    static func header() -> MotionRecordingHeader {
        MotionRecordingHeader(workoutId: UUID(), startedAt: start, device: "Watch5,2", wrist: "left", crown: "right")
    }

    /// A sink whose first sample arrives `delay` after the start, on a watch that has been up for `uptime`.
    static func sink(url: URL, header: MotionRecordingHeader, batch: Int = 250, uptime: TimeInterval = 90_000,
                     delay: TimeInterval = 0.5, onBatch: (@Sendable (Int) -> Void)? = nil) throws -> MotionFileSink {
        try MotionFileSink(url: url, header: header, batch: batch, uptime: { uptime },
                           now: { start.addingTimeInterval(delay) }, onBatch: onBatch)
    }

    static func append(_ sink: MotionFileSink, _ timestamp: TimeInterval, k: Double = 1) {
        sink.append(timestamp: timestamp, acceleration: MotionVector(x: 0.1 * k, y: -0.2 * k, z: 0.3 * k),
                    gravity: MotionVector(x: 0, y: -1, z: 0), rotation: MotionVector(x: k, y: 0, z: -k))
    }

    @Test func aWholeSessionReadsBackSampleForSample() throws {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let header = Self.header()
        let batches = Box<[Int]>([])
        let sink = try Self.sink(url: url, header: header) { batches.value.append($0) }
        // 12.34 s at 50 Hz; the first sample was measured 20 ms before it arrived.
        let first = 90_000 - 0.02
        for index in 0..<617 { Self.append(sink, first + Double(index) / 50, k: Double(index % 7)) }
        #expect(batches.value == [250, 500]) // two full batches written, 117 still waiting
        sink.close()
        #expect(batches.value == [250, 500, 617])
        #expect(sink.sampleCount == 617)

        let recording = try MotionRecordingCodec.decode(try Data(contentsOf: url))
        #expect(recording.header == header)
        #expect(recording.samples.count == 617)
        // Arrived 0.5 s after the start, measured 20 ms earlier.
        #expect(abs(recording.samples[0].time - 0.48) <= 0.001)
        #expect(abs(recording.samples[616].time - (0.48 + 616.0 / 50)) <= 0.001)
        for (index, sample) in recording.samples.enumerated() {
            #expect(abs(sample.time - (0.48 + Double(index) / 50)) <= 0.001)
            #expect(abs(sample.rotation.x - Double(index % 7)) <= 0.001)
            #expect(abs(sample.gravity.y + 1) <= 0.001)
        }
    }

    @Test func aFileLeftOpenWhenTheAppStopsKeepsItsWrittenBatches() throws {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try Self.sink(url: url, header: Self.header(), batch: 100)
        for index in 0..<250 { Self.append(sink, 90_000 + Double(index) / 50) }
        // Never closed: the last 50 samples were still in memory.
        let recording = try MotionRecordingCodec.decode(try Data(contentsOf: url))
        #expect(recording.samples.count == 200)
        sink.close()
    }

    @Test func nothingIsWrittenAfterClosing() throws {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try Self.sink(url: url, header: Self.header(), batch: 10)
        for index in 0..<15 { Self.append(sink, 90_000 + Double(index) / 50) }
        sink.close()
        Self.append(sink, 90_001)
        sink.close()
        #expect(sink.sampleCount == 15)
        #expect(try MotionRecordingCodec.decode(try Data(contentsOf: url)).samples.count == 15)
    }

    @Test func aRecordingWithNoSamplesIsJustItsHeader() throws {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let header = Self.header()
        let sink = try Self.sink(url: url, header: header)
        sink.close()
        let recording = try MotionRecordingCodec.decode(try Data(contentsOf: url))
        #expect(recording.header == header)
        #expect(recording.samples.isEmpty)
        #expect(sink.sampleCount == 0)
    }

    @Test func samplesOnAnotherClockArePlacedByArrivalNotDropped() throws {
        // AirPods stamp samples on their own clock (here: 12 s since they connected) while the watch has been up for
        // 25 hours. Read as uptime that would put every sample 25 hours off, past the recording's limit.
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try Self.sink(url: url, header: Self.header(), batch: 10, delay: 2)
        for index in 0..<30 { Self.append(sink, 12 + Double(index) / 25) }
        sink.close()
        let samples = try MotionRecordingCodec.decode(try Data(contentsOf: url)).samples
        #expect(samples.count == 30)
        #expect(abs(samples[0].time - 2) <= 0.001)
        #expect(abs(samples[29].time - (2 + 29.0 / 25)) <= 0.001)
    }

    @Test func aTimestampAheadOfTheUptimeIsAlsoPlacedByArrival() throws {
        // A clock that counts sleep (continuous time) runs ahead of the uptime.
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try Self.sink(url: url, header: Self.header(), batch: 10, uptime: 90_000, delay: 1)
        for index in 0..<10 { Self.append(sink, 400_000 + Double(index) / 50) }
        sink.close()
        let samples = try MotionRecordingCodec.decode(try Data(contentsOf: url)).samples
        #expect(samples.count == 10)
        #expect(abs(samples[0].time - 1) <= 0.001)
    }

    @Test func theRecordingStopsGrowingAtItsLimit() throws {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try Self.sink(url: url, header: Self.header(), batch: 2, delay: 0)
        Self.append(sink, 90_000)
        Self.append(sink, 90_000 + MotionRecordingFormat.maxDuration - 1)
        Self.append(sink, 90_000 + MotionRecordingFormat.maxDuration + 1)
        Self.append(sink, 90_000 + MotionRecordingFormat.maxDuration + 2)
        sink.close()
        #expect(sink.sampleCount == 2)
        #expect(try MotionRecordingCodec.decode(try Data(contentsOf: url)).samples.count == 2)
    }

    @Test func aNonFiniteTimestampIsSkipped() throws {
        let url = Self.temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try Self.sink(url: url, header: Self.header(), batch: 2)
        Self.append(sink, .nan)
        Self.append(sink, 90_000)
        sink.close()
        #expect(sink.sampleCount == 1)
    }

    @Test func aMissingFolderFailsWithoutLeavingASink() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("x.fnmo")
        #expect(throws: (any Error).self) { try Self.sink(url: url, header: Self.header()) }
    }
}

@Suite struct MotionClockTests {
    @Test func aSampleOnTheUptimeClockIsPlacedWhenItWasMeasured() {
        // Measured 0.3 s before it arrived, which was 1 s after the start.
        let offset = MotionClock.offset(firstTimestamp: 5_000 - 0.3, uptime: 5_000, elapsed: 1)
        #expect(abs((5_000 - 0.3) + offset - 0.7) < 1e-9)
    }

    @Test func anImplausibleAgeFallsBackToTheArrival() {
        for timestamp in [12.0, 4_000, 5_000 - 5.01, 5_000.5, 900_000] {
            let offset = MotionClock.offset(firstTimestamp: timestamp, uptime: 5_000, elapsed: 1)
            #expect(abs(timestamp + offset - 1) < 1e-9)
        }
        #expect(MotionClock.offset(firstTimestamp: 10, uptime: .nan, elapsed: 1) == -9)
    }
}

@Suite struct WatchLogTimeTests {
    static let now = Date(timeIntervalSince1970: 1_796_000_000)

    @Test func theWatchsTapTimeIsKept() {
        let tapped = Self.now.addingTimeInterval(-0.4)
        #expect(WatchLogTime.completionDate(issuedAt: tapped, now: Self.now, notBefore: nil) == tapped)
        // A queued command that arrived minutes later still says when the set ended.
        let queued = Self.now.addingTimeInterval(-240)
        #expect(WatchLogTime.completionDate(issuedAt: queued, now: Self.now,
                                            notBefore: Self.now.addingTimeInterval(-600)) == queued)
    }

    @Test func anUnbelievableTapTimeBecomesNow() {
        // The watch's clock ahead of the phone's.
        #expect(WatchLogTime.completionDate(issuedAt: Self.now.addingTimeInterval(2), now: Self.now, notBefore: nil)
                == Self.now)
        // Older than the limit.
        #expect(WatchLogTime.completionDate(issuedAt: Self.now.addingTimeInterval(-WatchLogTime.maxAge - 1),
                                            now: Self.now, notBefore: nil) == Self.now)
        // Before the set logged last (or the workout's start).
        #expect(WatchLogTime.completionDate(issuedAt: Self.now.addingTimeInterval(-30), now: Self.now,
                                            notBefore: Self.now.addingTimeInterval(-10)) == Self.now)
        // Exactly at the limits is still the tap.
        let edge = Self.now.addingTimeInterval(-WatchLogTime.maxAge)
        #expect(WatchLogTime.completionDate(issuedAt: edge, now: Self.now, notBefore: edge) == edge)
    }
}

@Suite struct MotionRecordingHealthTests {
    static let start = Date(timeIntervalSince1970: 1_796_000_000)

    static func health(after seconds: TimeInterval, recording: Bool = true, lastBatch: TimeInterval? = nil) -> MotionRecordingHealth {
        .at(start.addingTimeInterval(seconds), isRecording: recording, startedAt: start,
            lastBatchAt: lastBatch.map { start.addingTimeInterval($0) })
    }

    @Test func itStartsThenRecordsWhileBatchesLand() {
        #expect(Self.health(after: 3) == .starting)
        #expect(Self.health(after: 8, lastBatch: 5) == .recording)
        #expect(Self.health(after: 3_600, lastBatch: 3_595) == .recording)
    }

    @Test func noBatchForTwentySecondsIsStalled() {
        #expect(Self.health(after: 20) == .stalled) // never got a first batch
        #expect(Self.health(after: 60, lastBatch: 39) == .stalled)
        #expect(Self.health(after: 60, lastBatch: 41) == .recording)
    }

    @Test func notRecordingIsOff() {
        #expect(Self.health(after: 8, recording: false, lastBatch: 5) == .off)
        #expect(MotionRecordingHealth.at(Self.start, isRecording: true, startedAt: nil, lastBatchAt: nil) == .off)
    }
}
