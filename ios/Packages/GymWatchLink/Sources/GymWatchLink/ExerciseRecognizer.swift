import Foundation

// Which exercise is being done (owner, 2026-12-04, approved 2026-12-22): the watch compares a set's motion with how the
// owner's own earlier sets of the workout's exercises moved. Sure, it opens that exercise by itself; less sure, it
// asks; otherwise nothing happens. The phone learns the signatures from the watch's recordings (`MotionLearning`) and
// sends those of the running workout's exercises with its state.
//
// On the owner's ten recordings (2026-12-04 to 12-20) replayed as the watch sees them, each workout judged by the others
// only: with the right exercise shown (170 sets) it opened and asked nothing; with another one shown (24 sets, done out
// of order) it opened the right one 8 times, asked about the right one 4 times and stayed silent 12 times. Leg machines
// that leave the wrist still can't be told: no reps are found there at all.

/// How the wrist moves in a run of reps, as whole numbers (hundredths) so it travels small: how it is held (gravity),
/// how far it turns, how hard it moves, how the axes move together, and the pace. Scaled so that the plain distance
/// between two of them says how alike they are.
public struct MotionSignature: Codable, Sendable, Equatable {
    /// Bump when the numbers mean something else; learned ones of another version are learned again.
    public static let version = 1
    public static let length = 22

    public let values: [Int]

    public init(values: [Int]) { self.values = values }

    /// The signature of `group` in the stretch it was found in (`RepCounter`'s channels: gravity, acceleration).
    /// Nil for a stretch that doesn't hold it.
    public init?(channels: [[Double]], rate: Double, group: RepGroup) {
        let first = Int((group.start * rate).rounded())
        let last = Int((group.end * rate).rounded())
        guard channels.count == RepCounter.channelCount, let count = channels.first?.count,
              channels.allSatisfy({ $0.count == count }), first >= 0, last > first, last < count,
              group.period > 0 else { return nil }
        let size = Double(last - first + 1)
        let means: [Double] = channels.map { $0[first...last].reduce(0, +) / size }
        func covariance(_ a: Int, _ b: Int) -> Double {
            var sum = 0.0
            for index in first...last {
                let one: Double = channels[a][index] - means[a]
                let other: Double = channels[b][index] - means[b]
                sum += one * other
            }
            return sum / size
        }
        let spread: [Double] = channels.indices.map { covariance($0, $0).squareRoot() }
        var numbers: [Double] = []
        for axis in 0..<3 { numbers.append(means[axis] * 3) }
        for axis in 0..<3 { numbers.append(spread[axis] * 4) }
        for axis in 3..<6 { numbers.append(log(spread[axis] + 0.01) * 0.7) }
        for a in 0..<3 {
            for b in (a + 1)..<channels.count {
                let scale: Double = spread[a] * spread[b] + 1e-3
                numbers.append(covariance(a, b) / scale * 0.5)
            }
        }
        numbers.append(log(group.period))
        guard numbers.allSatisfy(\.isFinite) else { return nil }
        values = numbers.map { Int(($0 * 100).rounded()) }
    }

    /// 0 for the same motion; the owner's sets of one exercise are mostly within 1 of each other.
    public func distance(to other: MotionSignature) -> Double {
        guard values.count == other.values.count else { return .infinity }
        var sum = 0.0
        for (one, another) in zip(values, other.values) {
            let difference = Double(one) - Double(another)
            sum += difference * difference
        }
        return sum.squareRoot() / 100
    }

    // A bare array on the wire.
    public init(from decoder: Decoder) throws {
        values = try decoder.singleValueContainer().decode([Int].self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }
}

/// One exercise of the running workout and how the owner's earlier sets of it moved.
public struct WatchExerciseMotion: Codable, Sendable, Equatable {
    /// The workout entry's id.
    public let id: UUID
    public let signatures: [MotionSignature]

    public init(id: UUID, signatures: [MotionSignature]) {
        self.id = id
        self.signatures = signatures
    }
}

public enum ExerciseRecognizer {
    public enum Outcome: Sendable, Equatable {
        /// It looks most like the exercise shown.
        case shown
        /// Surely this one: open it.
        case open(UUID)
        /// Probably this one: ask.
        case ask(UUID)
        case unsure
    }

    /// To open: this close, and every other exercise (the shown one has to be known) this many times further.
    public static let openDistance = 1.2
    public static let openMargin = 1.5
    /// To ask.
    public static let askDistance = 1.6
    public static let askMargin = 1.3
    /// Either way every other exercise is also at least this much further: next to a set that fits almost exactly, one
    /// that fits very well would be many times further too.
    public static let minGap = 0.25
    /// A run of reps is looked at while its last rep is at most this long ago, seconds: later it is an old set.
    public static let freshness: TimeInterval = 20

    /// How far `signature` is from an exercise: the mean distance to its two nearest sets.
    static func distance(_ signature: MotionSignature, to known: [MotionSignature]) -> Double? {
        let nearest = known.map(signature.distance(to:)).filter(\.isFinite).sorted().prefix(2)
        return nearest.isEmpty ? nil : nearest.reduce(0, +) / Double(nearest.count)
    }

    public static func decide(_ signature: MotionSignature, among exercises: [WatchExerciseMotion],
                              shown: UUID) -> Outcome {
        let ranked = exercises.compactMap { exercise in
            distance(signature, to: exercise.signatures).map { (id: exercise.id, distance: $0) }
        }.sorted { $0.distance < $1.distance }
        guard let best = ranked.first else { return .unsure }
        guard best.id != shown else { return .shown }
        let second = ranked.count > 1 ? ranked[1].distance : .infinity
        if ranked.contains(where: { $0.id == shown }), best.distance <= openDistance,
           second >= max(openMargin * best.distance, best.distance + minGap) {
            return .open(best.id)
        }
        if best.distance <= askDistance, second >= max(askMargin * best.distance, best.distance + minGap) {
            return .ask(best.id)
        }
        return .unsure
    }
}

// MARK: Learning

/// A done set's signature, as the phone keeps it.
public struct LearnedMotion: Codable, Sendable, Equatable {
    public let exerciseId: String
    public let at: Date
    public let signature: MotionSignature

    public init(exerciseId: String, at: Date, signature: MotionSignature) {
        self.exerciseId = exerciseId
        self.at = at
        self.signature = signature
    }
}

public enum MotionLearning {
    /// A workout on the phone, with its done sets.
    public struct Workout: Sendable, Equatable {
        public struct DoneSet: Sendable, Equatable {
            public let exerciseId: String
            public let reps: Int
            public let completedAt: Date

            public init(exerciseId: String, reps: Int, completedAt: Date) {
                self.exerciseId = exerciseId
                self.reps = reps
                self.completedAt = completedAt
            }
        }

        public let id: UUID
        public let start: Date
        public let end: Date
        public let sets: [DoneSet]

        public init(id: UUID, start: Date, end: Date, sets: [DoneSet]) {
            self.id = id
            self.start = start
            self.end = end
            self.sets = sets
        }
    }

    /// A set teaches only when its reps were found where it was logged: the run ends at most this long before the log,
    /// and its count is at most `countSlack` off the logged reps.
    static let maxLogDelay: TimeInterval = 60
    static let countSlack = 3

    /// The signatures of `sets`' motion in `recording`.
    public static func learn(from recording: MotionRecording, sets: [Workout.DoneSet]) -> [LearnedMotion] {
        let thinned = Thinned(recording)
        let settings = RepCounterSettings()
        var previous = 0.0
        var learned: [LearnedMotion] = []
        for set in sets.sorted(by: { $0.completedAt < $1.completedAt }) {
            let end = set.completedAt.timeIntervalSince(recording.header.startedAt)
            let start = max(previous, end - MotionSetWindows.maxLength, 0)
            previous = max(previous, end)
            guard set.reps >= settings.minReps, let stretch = thinned.stretch(from: start, to: end),
                  let group = RepCounter.lastSet(channels: stretch, rate: thinned.rate, settings: settings),
                  Double(stretch[0].count) / thinned.rate - group.end < maxLogDelay,
                  abs(group.reps - set.reps) <= countSlack,
                  let signature = MotionSignature(channels: stretch, rate: thinned.rate, group: group) else { continue }
            learned.append(LearnedMotion(exerciseId: set.exerciseId, at: set.completedAt, signature: signature))
        }
        return learned
    }

    /// A recording as the watch's counter saw it: every few samples their mean (`RepSampleBuffer.keptRate`).
    struct Thinned {
        let rate: Double
        private var times: [Double] = []
        private var channels = [[Double]](repeating: [], count: RepCounter.channelCount)

        init(_ recording: MotionRecording) {
            let factor = max(1, Int((recording.header.sampleRate / RepSampleBuffer.keptRate).rounded()))
            rate = recording.header.sampleRate / Double(factor)
            var index = 0
            while index + factor <= recording.samples.count {
                let part = recording.samples[index..<(index + factor)]
                var sums = [Double](repeating: 0, count: RepCounter.channelCount)
                var time = 0.0
                for sample in part {
                    time += sample.time
                    sums[0] += sample.gravity.x
                    sums[1] += sample.gravity.y
                    sums[2] += sample.gravity.z
                    sums[3] += sample.acceleration.x
                    sums[4] += sample.acceleration.y
                    sums[5] += sample.acceleration.z
                }
                times.append(time / Double(factor))
                for channel in sums.indices { channels[channel].append(sums[channel] / Double(factor)) }
                index += factor
            }
        }

        /// The samples from `start` up to `end` seconds, nil when there are none.
        func stretch(from start: Double, to end: Double) -> [[Double]]? {
            let low = Self.firstIndex(in: times, from: start)
            let high = Self.firstIndex(in: times, from: end)
            return high > low ? channels.map { Array($0[low..<high]) } : nil
        }

        private static func firstIndex(in times: [Double], from time: Double) -> Int {
            var low = 0
            var high = times.count
            while low < high {
                let middle = (low + high) / 2
                if times[middle] < time { low = middle + 1 } else { high = middle }
            }
            return low
        }
    }
}

/// Everything the phone has learned, by recording, so each recording is read once.
public struct MotionSignatureLibrary: Codable, Sendable, Equatable {
    /// The newest sets of an exercise the watch is sent.
    public static let perExercise = 6
    /// A recording no workout matches is looked at again until it is this old (its workout may not be saved yet).
    public static let matchPatience: TimeInterval = 3 * 24 * 3_600

    public let version: Int
    /// By the recording's file name; empty for one there was nothing to learn from.
    public private(set) var recordings: [String: [LearnedMotion]]

    public init(recordings: [String: [LearnedMotion]] = [:]) {
        version = MotionSignature.version
        self.recordings = recordings
    }

    public var isCurrent: Bool { version == MotionSignature.version }

    public func contains(_ file: String) -> Bool { recordings[file] != nil }

    /// The newest signatures of an exercise, newest first.
    public func signatures(for exerciseId: String, limit: Int = perExercise) -> [MotionSignature] {
        recordings.values.joined().filter { $0.exerciseId == exerciseId }
            .sorted { $0.at > $1.at }.prefix(limit).map(\.signature)
    }

    /// Learns `file`'s recording (`data`) with the workout it belongs to. One that doesn't read, or is the AirPods',
    /// teaches nothing and isn't read again.
    public mutating func learn(file: String, data: Data, workouts: [MotionLearning.Workout], now: Date) {
        guard let recording = try? MotionRecordingCodec.decode(data), recording.header.source == nil else {
            recordings[file] = []
            return
        }
        let candidates = workouts.map { MotionWorkoutMatch.Candidate(id: $0.id, start: $0.start, end: $0.end) }
        let id = MotionWorkoutMatch.match(workoutId: recording.header.workoutId, start: recording.header.startedAt,
                                          end: recording.endedAt, candidates: candidates)
        if let id, let workout = workouts.first(where: { $0.id == id }) {
            recordings[file] = MotionLearning.learn(from: recording, sets: workout.sets)
        } else if now.timeIntervalSince(recording.header.startedAt) > Self.matchPatience {
            recordings[file] = []
        }
    }
}
