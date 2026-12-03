import Foundation
import Testing
@testable import GymWatchLink

@Suite struct MotionRecordingTests {
    static let start = Date(timeIntervalSince1970: 1_796_000_000.250)

    static func header(workoutId: UUID? = UUID()) -> MotionRecordingHeader {
        MotionRecordingHeader(workoutId: workoutId, startedAt: start, device: "Watch5,1", wrist: "left", crown: "right")
    }

    static func sample(_ time: Double, _ k: Double) -> MotionSample {
        MotionSample(time: time,
                     acceleration: MotionVector(x: 0.5 * k, y: -1.25 * k, z: 2 * k),
                     gravity: MotionVector(x: 0.1, y: -0.98, z: 0.05),
                     rotation: MotionVector(x: 3.2 * k, y: -0.5, z: 0.001))
    }

    static func file(_ header: MotionRecordingHeader, _ samples: [MotionSample]) throws -> Data {
        // Written the way the watch writes it: header, then records in batches.
        var data = try MotionRecordingCodec.encode(header: header)
        data.append(MotionRecordingCodec.encode(Array(samples.prefix(3))))
        data.append(MotionRecordingCodec.encode(Array(samples.dropFirst(3))))
        return data
    }

    @Test func roundTripsWithinTheQuantizationStep() throws {
        let header = Self.header()
        let samples = (0..<10).map { Self.sample(Double($0) / 50, Double($0) / 10) }
        let decoded = try MotionRecordingCodec.decode(try Self.file(header, samples))
        #expect(decoded.header == header)
        #expect(decoded.samples.count == samples.count)
        for (got, want) in zip(decoded.samples, samples) {
            #expect(abs(got.time - want.time) <= 0.0005)
            #expect(abs(got.acceleration.x - want.acceleration.x) <= 0.5 / MotionRecordingFormat.accelerationScale)
            #expect(abs(got.acceleration.y - want.acceleration.y) <= 0.5 / MotionRecordingFormat.accelerationScale)
            #expect(abs(got.acceleration.z - want.acceleration.z) <= 0.5 / MotionRecordingFormat.accelerationScale)
            #expect(abs(got.gravity.y - want.gravity.y) <= 0.5 / MotionRecordingFormat.gravityScale)
            #expect(abs(got.rotation.x - want.rotation.x) <= 0.5 / MotionRecordingFormat.rotationScale)
            #expect(abs(got.rotation.z - want.rotation.z) <= 0.5 / MotionRecordingFormat.rotationScale)
        }
        #expect(abs(decoded.duration - 0.18) < 0.001)
        #expect(abs(decoded.endedAt.timeIntervalSince(Self.start) - decoded.duration) < 0.000_01)
    }

    @Test func anAirPodsRecordingSaysSoAndAnOlderHeaderReadsAsTheWatchs() throws {
        let head = MotionRecordingHeader(workoutId: UUID(), startedAt: Self.start,
                                         source: MotionRecordingHeader.airPodsSource)
        let decoded = try MotionRecordingCodec.decode(try Self.file(head, [Self.sample(0, 1)]))
        #expect(decoded.header.source == "airpods")
        #expect(decoded.header == head)
        // A header written before `source` existed has none: the watch's own motion.
        #expect(try MotionRecordingCodec.decode(try Self.file(Self.header(), [])).header.source == nil)
    }

    @Test func eachSampleTakesTwentyTwoBytes() throws {
        let headerSize = try MotionRecordingCodec.encode(header: Self.header()).count
        let data = try Self.file(Self.header(), (0..<7).map { Self.sample(Double($0), 1) })
        #expect(data.count == headerSize + 7 * 22)
    }

    @Test func aFileCutShortReadsUpToItsLastWholeRecord() throws {
        var data = try Self.file(Self.header(), (0..<5).map { Self.sample(Double($0), 1) })
        data.removeLast(9)
        let decoded = try MotionRecordingCodec.decode(data)
        #expect(decoded.samples.count == 4)
        #expect(decoded.samples.last?.time == 3)
    }

    @Test func aFileWithOnlyItsHeaderHasNoSamples() throws {
        let decoded = try MotionRecordingCodec.decode(try MotionRecordingCodec.encode(header: Self.header(workoutId: nil)))
        #expect(decoded.samples.isEmpty)
        #expect(decoded.duration == 0)
        #expect(decoded.header.workoutId == nil)
    }

    @Test func outOfRangeValuesAreClampedNotWrapped() throws {
        let wild = MotionSample(time: -2, acceleration: MotionVector(x: 40, y: -40, z: .nan),
                                gravity: .zero, rotation: MotionVector(x: 100, y: -100, z: .infinity))
        let decoded = try MotionRecordingCodec.decode(try Self.file(Self.header(), [wild]))
        let got = try #require(decoded.samples.first)
        #expect(got.time == 0)
        #expect(got.acceleration.x == Double(Int16.max) / MotionRecordingFormat.accelerationScale)
        #expect(got.acceleration.y == Double(Int16.min) / MotionRecordingFormat.accelerationScale)
        #expect(got.acceleration.z == 0)
        #expect(got.rotation.x > 32 && got.rotation.y < -32)
        #expect(got.rotation.z == 0)
    }

    @Test func otherFilesAreRejected() {
        #expect(throws: MotionRecordingCodec.DecodingError.notARecording) {
            try MotionRecordingCodec.decode(Data("hello world".utf8))
        }
        var truncatedHeader = Data("FNMO".utf8)
        truncatedHeader.append(contentsOf: [200, 0, 0, 0, 123])
        #expect(throws: MotionRecordingCodec.DecodingError.malformedHeader) {
            try MotionRecordingCodec.decode(truncatedHeader)
        }
    }

    @Test func aNewerVersionIsRejected() throws {
        let newer = MotionRecordingHeader(version: MotionRecordingFormat.version + 1, workoutId: nil, startedAt: Self.start)
        #expect(throws: MotionRecordingCodec.DecodingError.unsupportedVersion(MotionRecordingFormat.version + 1)) {
            try MotionRecordingCodec.decode(try MotionRecordingCodec.encode(header: newer))
        }
    }

    @Test func fileNamesAreTheRecordingIdOnly() {
        let header = Self.header()
        #expect(header.fileName == "\(header.recordingId.uuidString).fnmo")
        #expect(MotionRecordingFormat.isFileName(header.fileName))
        #expect(!MotionRecordingFormat.isFileName("../\(header.fileName)"))
        #expect(!MotionRecordingFormat.isFileName("notes.fnmo"))
        #expect(!MotionRecordingFormat.isFileName(header.recordingId.uuidString + ".json"))
    }
}

@Suite struct MotionLabelTests {
    static let t0 = Date(timeIntervalSince1970: 1_796_000_000)

    @Test func theWatchsWorkoutWinsElseTheLargestOverlap() {
        let a = MotionWorkoutMatch.Candidate(id: UUID(), start: Self.t0, end: Self.t0.addingTimeInterval(3_600))
        let b = MotionWorkoutMatch.Candidate(id: UUID(), start: Self.t0.addingTimeInterval(3_000),
                                             end: Self.t0.addingTimeInterval(7_200))
        let start = Self.t0.addingTimeInterval(2_900), end = Self.t0.addingTimeInterval(5_000)
        #expect(MotionWorkoutMatch.match(workoutId: a.id, start: start, end: end, candidates: [a, b]) == a.id)
        #expect(MotionWorkoutMatch.match(workoutId: nil, start: start, end: end, candidates: [a, b]) == b.id)
        // An id the phone doesn't have (a discarded workout) falls back to the time.
        #expect(MotionWorkoutMatch.match(workoutId: UUID(), start: start, end: end, candidates: [a, b]) == b.id)
        // No overlap: no workout.
        #expect(MotionWorkoutMatch.match(workoutId: nil, start: Self.t0.addingTimeInterval(8_000),
                                         end: Self.t0.addingTimeInterval(9_000), candidates: [a, b]) == nil)
    }

    @Test func aSetsWindowRunsFromTheSetBeforeItCappedToThreeMinutes() {
        let first = UUID(), second = UUID(), third = UUID()
        let windows = MotionSetWindows.windows(
            completions: [(third, Self.t0.addingTimeInterval(700)), (first, Self.t0.addingTimeInterval(60)),
                          (second, Self.t0.addingTimeInterval(150))],
            workoutStart: Self.t0)
        #expect(windows.map(\.setId) == [first, second, third])
        #expect(windows[0].start == Self.t0) // the workout's start
        #expect(windows[0].end == Self.t0.addingTimeInterval(63))
        #expect(windows[1].start == Self.t0.addingTimeInterval(60)) // the set before
        #expect(windows[2].start == Self.t0.addingTimeInterval(520)) // capped: 180 s before its log
        #expect(windows[2].end == Self.t0.addingTimeInterval(703))
    }

    @Test func aSetLoggedBeforeTheWorkoutStartHasAnEmptyStart() {
        let id = UUID()
        let windows = MotionSetWindows.windows(completions: [(id, Self.t0.addingTimeInterval(-5))], workoutStart: Self.t0)
        #expect(windows.first?.start == Self.t0.addingTimeInterval(-5))
    }

    @Test func labelsRoundTripWithSecondsFromTheRecordingStart() throws {
        let recordingStart = Self.t0.addingTimeInterval(10)
        let set = MotionLabels.DoneSet(setId: UUID(), exerciseId: "bench", exerciseName: "Bench Press",
                                       exerciseNumber: 1, setNumber: 2, reps: 8, weightKg: 80, seconds: nil,
                                       kind: "working", completedAt: Self.t0.addingTimeInterval(100),
                                       windowStart: Self.t0.addingTimeInterval(40),
                                       windowEnd: Self.t0.addingTimeInterval(103), recordingStart: recordingStart)
        #expect(set.windowStartSeconds == 30)
        #expect(set.windowEndSeconds == 93)
        let labels = MotionLabels(exportedAt: Self.t0, recordings: [
            .init(file: "x.fnmo", header: MotionRecordingHeader(workoutId: nil, startedAt: recordingStart),
                  samples: 10, durationSeconds: 0.18,
                  workout: .init(id: UUID(), name: "Push", startedAt: Self.t0, endedAt: nil, sets: [set]))
        ])
        #expect(try MotionLabels.decode(labels.jsonData()) == labels)
    }
}
