import CoreMotion
import Foundation
import GymWatchLink
import os
import WatchKit

/// Records motion while the watch's workout session runs (automatic rep counting, step 1): the watch's own device
/// motion at 50 Hz (`MotionRecordingFormat`), and, when AirPods are connected to this watch and it can read them
/// (watchOS 11 or later), the head's motion too, in a second file (owner, 2026-12-03: would AirPods help counting?).
/// Both are written in batches on a background queue, then sent to the phone, whose export labels them with the sets
/// done meanwhile. The workout session keeps motion updates coming with the wrist down.
@MainActor
final class MotionRecorder {
    private(set) var isRecording = false
    private let manager = CMMotionManager()
    private let headphones = CMHeadphoneMotionManager()
    /// Serial: both handlers and the closing run on it, so a sink is only ever touched there.
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        queue.name = "fitnese.motion"
        return queue
    }()
    private var sink: MotionFileSink?
    private var headSink: MotionFileSink?
    private nonisolated static let log = Logger(subsystem: "com.rollins.gymrollins.watchkitapp", category: "motion")

    /// Recordings waiting to go to the phone (finished, or left over from a run that was stopped).
    nonisolated static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MotionRecordings", isDirectory: true)
    }

    func start(workoutId: UUID?) {
        guard !isRecording, manager.isDeviceMotionAvailable else { return }
        let device = WKInterfaceDevice.current()
        let startedAt = Date()
        let header = MotionRecordingHeader(workoutId: workoutId, startedAt: startedAt, device: Self.deviceModel(),
                                           wrist: device.wristLocation == .left ? "left" : "right",
                                           crown: device.crownOrientation == .left ? "left" : "right")
        guard let sink = Self.makeSink(header, clock: .sinceBoot) else { return }
        self.sink = sink
        isRecording = true
        manager.deviceMotionUpdateInterval = 1 / header.sampleRate
        manager.startDeviceMotionUpdates(to: queue, withHandler: Self.handler(for: sink))
        // The head, when this watch can read AirPods (false before watchOS 11, and on a watch without the feature).
        guard headphones.isDeviceMotionAvailable else { return }
        let headHeader = MotionRecordingHeader(workoutId: workoutId, startedAt: startedAt, device: Self.deviceModel(),
                                               source: MotionRecordingHeader.airPodsSource)
        guard let headSink = Self.makeSink(headHeader, clock: .firstArrival) else { return }
        self.headSink = headSink
        headphones.startDeviceMotionUpdates(to: queue, withHandler: Self.handler(for: headSink))
    }

    /// Stops and closes the files; `finished` runs (on the main actor) once the last batch is written. An AirPods
    /// file with nothing in it (none connected to this watch) is removed.
    func stop(finished: @escaping @MainActor () -> Void) {
        guard isRecording, let sink else { return }
        manager.stopDeviceMotionUpdates()
        let headSink = self.headSink
        if headSink != nil { headphones.stopDeviceMotionUpdates() }
        isRecording = false
        self.sink = nil
        self.headSink = nil
        queue.addOperation {
            sink.close()
            if let headSink {
                headSink.close()
                if headSink.sampleCount == 0 { try? FileManager.default.removeItem(at: headSink.url) }
            }
            Task { @MainActor in finished() }
        }
    }

    /// Finished recordings in the folder (not the ones being written).
    func pendingFiles() -> [URL] {
        let current = [sink?.url.lastPathComponent, headSink?.url.lastPathComponent].compactMap { $0 }
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil))
            ?? []
        return files.filter {
            MotionRecordingFormat.isFileName($0.lastPathComponent) && !current.contains($0.lastPathComponent)
        }
    }

    private static func makeSink(_ header: MotionRecordingHeader, clock: MotionFileSink.Clock) -> MotionFileSink? {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return try MotionFileSink(url: directory.appendingPathComponent(header.fileName), header: header,
                                      clock: clock)
        } catch {
            log.error("Motion file failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Built outside the main actor: CoreMotion calls it on `queue`. The watch's and the headphones' handlers have
    /// the same shape.
    private nonisolated static func handler(for sink: MotionFileSink) -> @Sendable (CMDeviceMotion?, Error?) -> Void {
        { motion, _ in
            guard let motion else { return }
            sink.append(time: motion.timestamp,
                        acceleration: MotionVector(x: motion.userAcceleration.x, y: motion.userAcceleration.y,
                                                   z: motion.userAcceleration.z),
                        gravity: MotionVector(x: motion.gravity.x, y: motion.gravity.y, z: motion.gravity.z),
                        rotation: MotionVector(x: motion.rotationRate.x, y: motion.rotationRate.y,
                                               z: motion.rotationRate.z))
        }
    }

    private static func deviceModel() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}

/// The open recording file. Used only on the recorder's serial queue after it's made, hence @unchecked Sendable.
final class MotionFileSink: @unchecked Sendable {
    /// What a sample's timestamp counts from.
    enum Clock {
        /// The watch's boot (its own CoreMotion samples).
        case sinceBoot
        /// The headphones' own clock: the first sample is placed when it arrives, the rest by their spacing.
        case firstArrival
    }

    let url: URL
    private(set) var sampleCount = 0
    private let handle: FileHandle
    private let startedAt: Date
    private let clock: Clock
    /// Added to a sample's timestamp to get seconds since the recording started.
    private var offset: TimeInterval?
    private var buffer: [MotionSample] = []
    private var closed = false
    /// 5 s of samples per write.
    private static let batch = 250

    init(url: URL, header: MotionRecordingHeader, clock: Clock) throws {
        self.url = url
        self.clock = clock
        startedAt = header.startedAt
        try MotionRecordingCodec.encode(header: header).write(to: url, options: .atomic)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    func append(time timestamp: TimeInterval, acceleration: MotionVector, gravity: MotionVector,
                rotation: MotionVector) {
        guard !closed else { return }
        let offset = self.offset ?? {
            switch clock {
            case .sinceBoot:
                return Date(timeIntervalSinceNow: -ProcessInfo.processInfo.systemUptime).timeIntervalSince(startedAt)
            case .firstArrival:
                return Date().timeIntervalSince(startedAt) - timestamp
            }
        }()
        self.offset = offset
        let time = timestamp + offset
        guard time <= MotionRecordingFormat.maxDuration else { return }
        buffer.append(MotionSample(time: time, acceleration: acceleration, gravity: gravity, rotation: rotation))
        sampleCount += 1
        if buffer.count >= Self.batch { flush() }
    }

    func close() {
        guard !closed else { return }
        flush()
        closed = true
        try? handle.close()
    }

    private func flush() {
        guard !buffer.isEmpty else { return }
        do {
            try handle.write(contentsOf: MotionRecordingCodec.encode(buffer))
        } catch {
            closed = true // disk full or file gone: keep what's written
        }
        buffer.removeAll(keepingCapacity: true)
    }
}
