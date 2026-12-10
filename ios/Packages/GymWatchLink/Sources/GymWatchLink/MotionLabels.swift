import Foundation

// The phone's motion export (labels.json next to the .fnmo files): every recording with the workout it belongs to and
// that workout's done sets, each with the stretch of the recording it was done in. The logged reps are the truth a rep
// counter is tested against; from version 2 a set also carries what the watch itself had counted and the reps it was
// planned with (`DoneSet.watch`), which tells a corrected count from an accepted one.

/// The workout a recording belongs to: the one the watch named, else the one it overlaps most.
public enum MotionWorkoutMatch {
    public struct Candidate: Sendable, Equatable {
        public let id: UUID
        public let start: Date
        public let end: Date

        public init(id: UUID, start: Date, end: Date) {
            self.id = id
            self.start = start
            self.end = end
        }
    }

    public static func match(workoutId: UUID?, start: Date, end: Date, candidates: [Candidate]) -> UUID? {
        if let workoutId, candidates.contains(where: { $0.id == workoutId }) { return workoutId }
        let overlaps = candidates.map { candidate in
            (candidate.id, min(end, candidate.end).timeIntervalSince(max(start, candidate.start)))
        }
        guard let best = overlaps.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return best.0
    }
}

/// Where in the recording a done set happened. The set is logged when it ends, so its window runs from the set logged
/// before it (any exercise; the rest is in there too) — at most `maxLength` back — to `tail` after its own log time.
public enum MotionSetWindows {
    public static let maxLength: TimeInterval = 180
    public static let tail: TimeInterval = 3

    public struct Window: Sendable, Equatable {
        public let setId: UUID
        public let start: Date
        public let end: Date
    }

    /// `completions`: the workout's done sets and when each was logged, in any order.
    public static func windows(completions: [(setId: UUID, completedAt: Date)], workoutStart: Date) -> [Window] {
        let sorted = completions.sorted { $0.completedAt < $1.completedAt }
        var previous = workoutStart
        var result: [Window] = []
        for completion in sorted {
            let start = max(previous, completion.completedAt.addingTimeInterval(-maxLength))
            result.append(Window(setId: completion.setId, start: min(start, completion.completedAt),
                                 end: completion.completedAt.addingTimeInterval(tail)))
            previous = max(previous, completion.completedAt)
        }
        return result
    }
}

public struct MotionLabels: Codable, Sendable, Equatable {
    /// 2: sets carry `watch` (what the watch counted). Version 1 files have none.
    public static let currentVersion = 2

    public let version: Int
    public let exportedAt: Date
    public let recordings: [Recording]

    public init(exportedAt: Date, recordings: [Recording]) {
        self.version = Self.currentVersion
        self.exportedAt = exportedAt
        self.recordings = recordings
    }

    public struct Recording: Codable, Sendable, Equatable {
        /// The .fnmo file next to labels.json.
        public let file: String
        public let header: MotionRecordingHeader
        public let samples: Int
        public let durationSeconds: Double
        /// Nil: no workout on the phone matches (discarded, or not synced yet).
        public let workout: Workout?

        public init(file: String, header: MotionRecordingHeader, samples: Int, durationSeconds: Double,
                    workout: Workout?) {
            self.file = file
            self.header = header
            self.samples = samples
            self.durationSeconds = durationSeconds
            self.workout = workout
        }
    }

    public struct Workout: Codable, Sendable, Equatable {
        public let id: UUID
        public let name: String
        public let startedAt: Date
        public let endedAt: Date?
        public let sets: [DoneSet]

        public init(id: UUID, name: String, startedAt: Date, endedAt: Date?, sets: [DoneSet]) {
            self.id = id
            self.name = name
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.sets = sets
        }
    }

    public struct DoneSet: Codable, Sendable, Equatable {
        public let setId: UUID
        public let exerciseId: String
        public let exerciseName: String
        /// The exercise's place in the workout and the set's place in the exercise, from 1.
        public let exerciseNumber: Int
        public let setNumber: Int
        public let reps: Int
        public let weightKg: Double
        /// Seconds, for a timed set.
        public let seconds: Int?
        /// "warmup", "working", "drop", "cooldown".
        public let kind: String
        public let completedAt: Date
        /// The set's window, as dates and as seconds from the recording's start (may be negative or past its end when
        /// the recording doesn't cover it).
        public let windowStart: Date
        public let windowEnd: Date
        public let windowStartSeconds: Double
        public let windowEndSeconds: Double
        /// What the watch told the phone as the set was logged: the reps it had counted (absent: none), the reps the
        /// set was planned with, and whether it was logged on the watch. Nil: the watch said nothing about this set
        /// (a build before `WatchAction.repCount`, or its app wasn't running).
        public let watch: RepCountEntry?

        public init(setId: UUID, exerciseId: String, exerciseName: String, exerciseNumber: Int, setNumber: Int,
                    reps: Int, weightKg: Double, seconds: Int?, kind: String, completedAt: Date, windowStart: Date,
                    windowEnd: Date, recordingStart: Date, watch: RepCountEntry? = nil) {
            self.watch = watch
            self.setId = setId
            self.exerciseId = exerciseId
            self.exerciseName = exerciseName
            self.exerciseNumber = exerciseNumber
            self.setNumber = setNumber
            self.reps = reps
            self.weightKg = weightKg
            self.seconds = seconds
            self.kind = kind
            self.completedAt = completedAt
            self.windowStart = windowStart
            self.windowEnd = windowEnd
            self.windowStartSeconds = windowStart.timeIntervalSince(recordingStart)
            self.windowEndSeconds = windowEnd.timeIntervalSince(recordingStart)
        }
    }

    /// Pretty, sorted JSON with ISO 8601 dates.
    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> MotionLabels {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MotionLabels.self, from: data)
    }
}
