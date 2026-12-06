import CoreMotion
import Foundation
import GymWatchLink
import Observation
import os
import WatchKit

/// Records motion while the watch's workout session runs (automatic rep counting, step 1): the watch's own device
/// motion at 50 Hz (`MotionRecordingFormat`), and, when AirPods are connected to this watch and it can read them,
/// the head's motion too, in a second file (owner, 2026-12-03: would AirPods help counting?). Apple lists
/// `CMHeadphoneMotionManager` for watchOS, but developers report it unavailable there, and AirPods playing from the
/// iPhone aren't this watch's to read: expect no head file until a recording shows otherwise.
/// Both are written in batches on a background queue (`MotionFileSink`), then sent to the phone, whose export labels
/// them with the sets done meanwhile. The workout session keeps motion updates coming with the wrist down.
///
/// Every closure CoreMotion or the queue runs is built in a `nonisolated static` function: one written inside these
/// main-actor methods would be main-actor-isolated, and Swift 6 stops the app when such a closure runs on another
/// queue (the watch-link crashes of builds 10, 20 and 22).
@MainActor
@Observable
final class MotionRecorder {
    private(set) var isRecording = false
    /// The wrist's samples written so far in this recording, and when the last batch landed (one every 5 s): what the
    /// workout screen's motion mark reads (`MotionRecordingHealth`).
    private(set) var samples = 0
    private(set) var startedAt: Date?
    private(set) var lastBatchAt: Date?

    /// Whether the wrist's motion is really being written right now.
    func health(at now: Date) -> MotionRecordingHealth {
        MotionRecordingHealth.at(now, isRecording: isRecording, startedAt: startedAt, lastBatchAt: lastBatchAt)
    }

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private let headphones = CMHeadphoneMotionManager()
    /// Serial: both handlers and the closing run on it, so a sink is only ever touched there.
    @ObservationIgnored private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        queue.name = "fitnese.motion"
        return queue
    }()
    @ObservationIgnored private var sink: MotionFileSink?
    @ObservationIgnored private var headSink: MotionFileSink?
    /// The last minutes of the wrist's motion, for counting the reps of the set just done (`RepCounter`). Filled on
    /// the motion queue next to the file.
    @ObservationIgnored let repSamples = RepSampleBuffer()
    /// The recording the progress on screen belongs to (a late batch of the one before is ignored).
    @ObservationIgnored private var recordingId: UUID?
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
        guard let sink = Self.makeSink(header, onBatch: Self.progress(to: self, recording: header.recordingId)) else {
            return
        }
        self.sink = sink
        recordingId = header.recordingId
        samples = 0
        self.startedAt = startedAt
        lastBatchAt = nil
        isRecording = true
        repSamples.reset()
        manager.deviceMotionUpdateInterval = 1 / header.sampleRate
        manager.startDeviceMotionUpdates(to: queue, withHandler: Self.handler(for: sink, reps: repSamples))
        // The head, when this watch can read AirPods (see above: usually it can't).
        guard headphones.isDeviceMotionAvailable else { return }
        let headHeader = MotionRecordingHeader(workoutId: workoutId, startedAt: startedAt, device: Self.deviceModel(),
                                               source: MotionRecordingHeader.airPodsSource)
        guard let headSink = Self.makeSink(headHeader, onBatch: nil) else { return }
        self.headSink = headSink
        headphones.startDeviceMotionUpdates(to: queue, withHandler: Self.handler(for: headSink, reps: nil))
    }

    /// Stops and closes the files; `finished` runs (on the main actor) once the last batch is written. An AirPods
    /// file with nothing in it (none connected to this watch) is removed.
    func stop(finished: @escaping @MainActor @Sendable () -> Void) {
        guard isRecording, let sink else { return }
        manager.stopDeviceMotionUpdates()
        let headSink = self.headSink
        if headSink != nil { headphones.stopDeviceMotionUpdates() }
        isRecording = false
        self.sink = nil
        self.headSink = nil
        recordingId = nil
        queue.addOperation(Self.closing(sink, head: headSink, finished: finished))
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

    private func batchWritten(_ count: Int, recording: UUID) {
        guard recording == recordingId else { return }
        samples = count
        lastBatchAt = Date()
    }

    private static func makeSink(_ header: MotionRecordingHeader,
                                 onBatch: (@Sendable (Int) -> Void)?) -> MotionFileSink? {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return try MotionFileSink(url: directory.appendingPathComponent(header.fileName), header: header,
                                      onBatch: onBatch)
        } catch {
            log.error("Motion file failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// CoreMotion calls it on `queue`. The watch's and the headphones' handlers have the same shape; where a sample
    /// sits in the recording is worked out from its own timestamp (`MotionClock`). The wrist's samples also go to
    /// `reps`, the rep counter's buffer.
    private nonisolated static func handler(for sink: MotionFileSink,
                                            reps: RepSampleBuffer?) -> @Sendable (CMDeviceMotion?, Error?) -> Void {
        { motion, _ in
            guard let motion else { return }
            let acceleration = MotionVector(x: motion.userAcceleration.x, y: motion.userAcceleration.y,
                                            z: motion.userAcceleration.z)
            let gravity = MotionVector(x: motion.gravity.x, y: motion.gravity.y, z: motion.gravity.z)
            sink.append(timestamp: motion.timestamp, acceleration: acceleration, gravity: gravity,
                        rotation: MotionVector(x: motion.rotationRate.x, y: motion.rotationRate.y,
                                               z: motion.rotationRate.z))
            reps?.append(acceleration: acceleration, gravity: gravity)
        }
    }

    /// The sink calls it on `queue` after each batch; the count reaches the screen on the main actor.
    private nonisolated static func progress(to recorder: MotionRecorder, recording: UUID) -> @Sendable (Int) -> Void {
        { [weak recorder] count in
            guard let recorder else { return }
            Task { @MainActor in recorder.batchWritten(count, recording: recording) }
        }
    }

    /// Runs on `queue` after the last sample's handler: writes what's left, closes, then tells the main actor.
    private nonisolated static func closing(_ sink: MotionFileSink, head: MotionFileSink?,
                                            finished: @escaping @MainActor @Sendable () -> Void) -> @Sendable () -> Void {
        {
            sink.close()
            if let head {
                head.close()
                if head.sampleCount == 0 { try? FileManager.default.removeItem(at: head.url) }
            }
            Task { @MainActor in finished() }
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
