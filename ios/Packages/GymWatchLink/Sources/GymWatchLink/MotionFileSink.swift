import Foundation

/// Where a motion sample sits in its recording. CoreMotion stamps a sample with seconds on its own clock; the
/// recording wants seconds since it started.
///
/// Apple only promises "seconds since the device booted". In practice the watch's samples are on the clock
/// `ProcessInfo.systemUptime` reads, so a sample's age is known and it is placed when it was measured. That is an
/// implementation detail, and AirPods stamp theirs on a clock of their own, so the age is only believed when it is
/// plausible; otherwise the first sample is placed when it arrives and the rest by their spacing. Trusting the uptime
/// blindly would, with another clock, put every sample hours off and drop the whole recording.
public enum MotionClock {
    /// The oldest a just-delivered sample can be for its timestamp to count as on the uptime clock.
    public static let maxPlausibleAge: TimeInterval = 5

    /// Seconds to add to every timestamp of a recording, worked out from its first sample.
    /// - Parameters:
    ///   - firstTimestamp: the first sample's own timestamp.
    ///   - uptime: `ProcessInfo.systemUptime` when it arrived.
    ///   - elapsed: seconds from the recording's start to its arrival.
    public static func offset(firstTimestamp: TimeInterval, uptime: TimeInterval, elapsed: TimeInterval) -> TimeInterval {
        let age = uptime - firstTimestamp
        let believed = age.isFinite && age >= 0 && age <= maxPlausibleAge ? age : 0
        return elapsed - believed - firstTimestamp
    }
}

/// An open recording file: the header, then samples appended in batches. Not thread-safe by itself: after it's made
/// it is used on one serial queue only (the watch's motion queue), hence @unchecked Sendable.
public final class MotionFileSink: @unchecked Sendable {
    public let url: URL
    /// Samples taken so far (written or waiting in the current batch).
    public private(set) var sampleCount = 0
    /// False once a write failed (disk full, file gone); what was written stays.
    public private(set) var isWritable = true
    private let handle: FileHandle
    private let startedAt: Date
    private let batch: Int
    private let uptime: @Sendable () -> TimeInterval
    private let now: @Sendable () -> Date
    private let onBatch: (@Sendable (Int) -> Void)?
    /// Added to a sample's timestamp to get seconds since the recording started (`MotionClock`).
    private var offset: TimeInterval?
    private var buffer: [MotionSample] = []
    private var closed = false

    /// 5 s of samples per write at 50 Hz.
    public static let defaultBatch = 250

    /// Writes the header to `url` (replacing a file there) and leaves the file open for samples.
    /// - Parameter onBatch: called on the caller's queue after each batch is written, with the samples so far.
    public init(url: URL, header: MotionRecordingHeader, batch: Int = MotionFileSink.defaultBatch,
                uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                now: @escaping @Sendable () -> Date = { Date() },
                onBatch: (@Sendable (Int) -> Void)? = nil) throws {
        self.url = url
        self.batch = max(1, batch)
        self.uptime = uptime
        self.now = now
        self.onBatch = onBatch
        startedAt = header.startedAt
        try MotionRecordingCodec.encode(header: header).write(to: url, options: .atomic)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        buffer.reserveCapacity(self.batch)
    }

    /// One sample, with CoreMotion's own timestamp. Dropped once the file is closed, a write failed, or the
    /// recording has reached `MotionRecordingFormat.maxDuration`.
    public func append(timestamp: TimeInterval, acceleration: MotionVector, gravity: MotionVector,
                       rotation: MotionVector) {
        guard !closed, isWritable, timestamp.isFinite else { return }
        let offset = self.offset ?? MotionClock.offset(firstTimestamp: timestamp, uptime: uptime(),
                                                       elapsed: now().timeIntervalSince(startedAt))
        self.offset = offset
        let time = timestamp + offset
        guard time <= MotionRecordingFormat.maxDuration else { return }
        buffer.append(MotionSample(time: time, acceleration: acceleration, gravity: gravity, rotation: rotation))
        sampleCount += 1
        if buffer.count >= batch { flush() }
    }

    /// Writes what's waiting and closes the file. Safe to call twice.
    public func close() {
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
            isWritable = false // keep what's written; the samples of this batch are lost
            sampleCount -= buffer.count
        }
        buffer.removeAll(keepingCapacity: true)
        if isWritable { onBatch?(sampleCount) }
    }
}

/// Whether a running recording is really writing, for the workout screen's motion mark: the owner can't see a file
/// grow, and a recording that silently stayed empty would waste the workout it was meant to capture.
public enum MotionRecordingHealth: Sendable, Equatable {
    /// Not recording (no session, or the watch has no motion sensors to read).
    case off
    /// Started; the first batch isn't due yet.
    case starting
    /// Batches keep landing.
    case recording
    /// Recording, but no batch for too long: nothing is being written.
    case stalled

    /// A batch lands every 5 s; this long without one means samples stopped coming.
    public static let stallAfter: TimeInterval = 20

    public static func at(_ now: Date, isRecording: Bool, startedAt: Date?, lastBatchAt: Date?) -> MotionRecordingHealth {
        guard isRecording, let startedAt else { return .off }
        guard let lastBatchAt else {
            return now.timeIntervalSince(startedAt) < stallAfter ? .starting : .stalled
        }
        return now.timeIntervalSince(lastBatchAt) < stallAfter ? .recording : .stalled
    }
}
