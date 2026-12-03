import CoreMotion
import Foundation
import GymWatchLink
import os
import WatchKit

/// Records the watch's motion while its workout session runs (automatic rep counting, step 1): device motion at 50 Hz
/// (`MotionRecordingFormat`), written to a file in batches on a background queue, then sent to the phone, whose export
/// labels it with the sets done meanwhile. The workout session keeps motion updates coming with the wrist down.
@MainActor
final class MotionRecorder {
    private(set) var isRecording = false
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        queue.name = "fitnese.motion"
        return queue
    }()
    private var sink: MotionFileSink?
    private nonisolated static let log = Logger(subsystem: "com.rollins.gymrollins.watchkitapp", category: "motion")

    /// Recordings waiting to go to the phone (finished, or left over from a run that was stopped).
    nonisolated static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MotionRecordings", isDirectory: true)
    }

    func start(workoutId: UUID?) {
        guard !isRecording, manager.isDeviceMotionAvailable else { return }
        let device = WKInterfaceDevice.current()
        let header = MotionRecordingHeader(workoutId: workoutId, startedAt: Date(), device: Self.deviceModel(),
                                           wrist: device.wristLocation == .left ? "left" : "right",
                                           crown: device.crownOrientation == .left ? "left" : "right")
        let sink: MotionFileSink
        do {
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            sink = try MotionFileSink(url: Self.directory.appendingPathComponent(header.fileName), header: header)
        } catch {
            Self.log.error("Motion file failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        self.sink = sink
        isRecording = true
        manager.deviceMotionUpdateInterval = 1 / header.sampleRate
        manager.startDeviceMotionUpdates(to: queue, withHandler: Self.handler(for: sink))
    }

    /// Stops and closes the file; `finished` runs (on the main actor) once the last batch is written.
    func stop(finished: @escaping @MainActor () -> Void) {
        guard isRecording, let sink else { return }
        manager.stopDeviceMotionUpdates()
        isRecording = false
        self.sink = nil
        queue.addOperation {
            sink.close()
            Task { @MainActor in finished() }
        }
    }

    /// Finished recordings in the folder (not the one being written).
    func pendingFiles() -> [URL] {
        let current = sink?.url.lastPathComponent
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil))
            ?? []
        return files.filter { MotionRecordingFormat.isFileName($0.lastPathComponent) && $0.lastPathComponent != current }
    }

    /// Built outside the main actor: CoreMotion calls it on `queue`.
    private nonisolated static func handler(for sink: MotionFileSink) -> CMDeviceMotionHandler {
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
    let url: URL
    private let handle: FileHandle
    private let startedAt: Date
    /// CoreMotion timestamps count from boot; this turns them into dates.
    private let bootDate: Date
    private var buffer: [MotionSample] = []
    private var closed = false
    /// 5 s of samples per write.
    private static let batch = 250

    init(url: URL, header: MotionRecordingHeader) throws {
        self.url = url
        startedAt = header.startedAt
        bootDate = Date(timeIntervalSinceNow: -ProcessInfo.processInfo.systemUptime)
        try MotionRecordingCodec.encode(header: header).write(to: url, options: .atomic)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    func append(time timestamp: TimeInterval, acceleration: MotionVector, gravity: MotionVector,
                rotation: MotionVector) {
        guard !closed else { return }
        let time = bootDate.addingTimeInterval(timestamp).timeIntervalSince(startedAt)
        guard time <= MotionRecordingFormat.maxDuration else { return }
        buffer.append(MotionSample(time: time, acceleration: acceleration, gravity: gravity, rotation: rotation))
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
