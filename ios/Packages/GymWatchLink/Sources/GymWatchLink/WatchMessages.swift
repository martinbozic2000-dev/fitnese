import Foundation

/// The phone <-> watch protocol version. Bump it for a change an older peer can't decode; a peer ignores payloads with a
/// newer version (and logs it) instead of misreading them.
public enum WatchProtocol {
    public static let version = 1
}

public enum WatchWeightUnit: String, Codable, Sendable {
    case kg, lb
}

/// The loadable totals for one exercise, in the user's unit: `offset + k × step` (a 45 lb bar with 5 lb plates is
/// 5 + k × 10). The Digital Crown moves along it.
public struct WatchLoadGrid: Codable, Sendable, Equatable {
    public let unit: WatchWeightUnit
    public let step: Double
    public let offset: Double

    public init(unit: WatchWeightUnit, step: Double, offset: Double) {
        self.unit = unit
        self.step = step
        self.offset = offset
    }
}

public struct WatchRest: Codable, Sendable, Equatable {
    public let startedAt: Date
    public let endsAt: Date

    public init(startedAt: Date, endsAt: Date) {
        self.startedAt = startedAt
        self.endsAt = endsAt
    }
}

/// One set of the exercise the phone shows, for the watch's set list.
public struct WatchSetRow: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    /// The set badge: "WU" (warm-up), "D" (drop set), "CD" (cool-down) or the working set's number.
    public let label: String
    /// "10 × 35 kg", "45 s".
    public let detail: String
    public let done: Bool
    /// Where the set ends: `WatchEffort.failure` / `.reserve`; nil for warm-ups, cool-downs (and older phones).
    public let effort: WatchEffort?

    public init(id: UUID, label: String, detail: String, done: Bool, effort: WatchEffort? = nil) {
        self.id = id
        self.label = label
        self.detail = detail
        self.done = done
        self.effort = effort
    }
}

/// How hard a set is meant to be (the phone's `EffortTarget`), marked beside its planned reps (owner, 2026-12-14).
public enum WatchEffort: String, Codable, Sendable {
    /// To failure: a flame.
    case failure
    /// Stop with 1–2 reps left.
    case reserve

    public var symbol: String { self == .failure ? "flame.fill" : "shield.lefthalf.filled" }
    public var title: String { self == .failure ? "do odpovedi" : "1–2 v rezervi" }
}

/// One exercise of the running workout, for the watch's list of them (owner, 2026-12-03: one clean list like
/// Motra's instead of previous / next arrows): its name and how many of its sets are done.
public struct WatchExerciseRow: Codable, Sendable, Equatable, Identifiable {
    /// The workout entry's id.
    public let id: UUID
    public let name: String
    public let doneSets: Int
    public let totalSets: Int

    public init(id: UUID, name: String, doneSets: Int, totalSets: Int) {
        self.id = id
        self.name = name
        self.doneSets = doneSets
        self.totalSets = totalSets
    }

    /// Every set logged.
    public var isDone: Bool { totalSets > 0 && doneSets >= totalSets }
}

extension Array where Element == WatchExerciseRow {
    /// The watch's order: a finished exercise goes to the very bottom (owner, 2026-12-06), the others keep the
    /// workout's order. The one shown stays where it is, so a tap on a done exercise doesn't make it jump.
    public func doneLast(shown: UUID?) -> [WatchExerciseRow] {
        let moved = { (row: WatchExerciseRow) in row.isDone && row.id != shown }
        return filter { !moved($0) } + filter(moved)
    }
}

/// A routine the watch can start ("Predloge").
public struct WatchRoutine: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let name: String
    public let exerciseCount: Int

    public init(id: UUID, name: String, exerciseCount: Int) {
        self.id = id
        self.name = name
        self.exerciseCount = exerciseCount
    }
}

/// The set a Log set tap completes: the next undone set of the exercise the phone shows (Live Activity rules).
public struct WatchNextSet: Codable, Sendable, Equatable {
    public let entryId: UUID
    public let setId: UUID
    public let exerciseName: String
    /// "Set 3/5", "Warm-up 1/2".
    public let setLabel: String
    /// "135 lb × 8", "45 s", "20 min · 3.1 mi".
    public let setDetail: String
    /// Reps-based sets only (time and cardio sets are logged on the phone).
    public let canLog: Bool
    /// Planned weight in `grid.unit`, and planned reps.
    public let weight: Double
    public let reps: Int
    public let grid: WatchLoadGrid
    /// Where the set ends (to failure / 1–2 in reserve); nil for warm-ups, cool-downs (and older phones).
    public let effort: WatchEffort?

    public init(entryId: UUID, setId: UUID, exerciseName: String, setLabel: String, setDetail: String, canLog: Bool,
                weight: Double, reps: Int, grid: WatchLoadGrid, effort: WatchEffort? = nil) {
        self.effort = effort
        self.entryId = entryId
        self.setId = setId
        self.exerciseName = exerciseName
        self.setLabel = setLabel
        self.setDetail = setDetail
        self.canLog = canLog
        self.weight = weight
        self.reps = reps
        self.grid = grid
    }
}

/// The workout in progress on the phone.
public struct WatchWorkout: Codable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let startedAt: Date
    /// Paused time so far (not counting a pause still running since `pausedAt`).
    public let pausedSeconds: TimeInterval
    public let pausedAt: Date?
    /// Nil once no set is left (then `status` says why: "All sets done", "Add an exercise").
    public let next: WatchNextSet?
    public let status: String
    public let rest: WatchRest?
    public let hasPrevious: Bool
    public let hasNext: Bool
    /// The phone accepted this watch's claim to write the workout to Apple Health.
    public let watchRecordsHealth: Bool
    /// The shown exercise's name and its sets (nil from an older phone).
    public let exerciseName: String?
    public let sets: [WatchSetRow]?
    /// The shown exercise's place in the workout ("2/6").
    public let exerciseNumber: Int?
    public let exerciseCount: Int?
    /// Weight × reps of every done set so far, in `unit`.
    public let liftedTotal: Double?
    public let unit: WatchWeightUnit?
    /// Every exercise of the workout in order, and the entry the phone shows (nil from an older phone).
    public let exercises: [WatchExerciseRow]?
    public let shownEntryId: UUID?
    /// How the owner's earlier sets of these exercises moved, for telling which one is being done
    /// (`ExerciseRecognizer`); exercises nothing is known of are left out. Nil: none known, or an older phone.
    public let motions: [WatchExerciseMotion]?

    public init(id: UUID, name: String, startedAt: Date, pausedSeconds: TimeInterval, pausedAt: Date?,
                next: WatchNextSet?, status: String, rest: WatchRest?, hasPrevious: Bool, hasNext: Bool,
                watchRecordsHealth: Bool, exerciseName: String? = nil, sets: [WatchSetRow]? = nil,
                exerciseNumber: Int? = nil, exerciseCount: Int? = nil, liftedTotal: Double? = nil,
                unit: WatchWeightUnit? = nil, exercises: [WatchExerciseRow]? = nil, shownEntryId: UUID? = nil,
                motions: [WatchExerciseMotion]? = nil) {
        self.motions = motions
        self.exercises = exercises
        self.shownEntryId = shownEntryId
        self.exerciseName = exerciseName
        self.sets = sets
        self.exerciseNumber = exerciseNumber
        self.exerciseCount = exerciseCount
        self.liftedTotal = liftedTotal
        self.unit = unit
        self.id = id
        self.name = name
        self.startedAt = startedAt
        self.pausedSeconds = pausedSeconds
        self.pausedAt = pausedAt
        self.next = next
        self.status = status
        self.rest = rest
        self.hasPrevious = hasPrevious
        self.hasNext = hasNext
        self.watchRecordsHealth = watchRecordsHealth
    }
}

extension WatchWorkout {
    /// Done sets over the whole workout (nil from a phone build without the exercise list).
    public var doneSetCount: Int? { exercises.map { $0.reduce(0) { $0 + $1.doneSets } } }
}

/// How the last workout ended (kept in every state, so a watch that missed the moment still learns it).
public struct WatchEndedWorkout: Codable, Sendable, Equatable {
    public let workoutId: UUID
    public let endedAt: Date
    /// False: discarded (nothing is saved anywhere).
    public let finished: Bool
    /// The watch's Health claim was accepted: the watch saves the Health workout and the phone doesn't.
    public let watchRecordsHealth: Bool
    /// When the owner tapped Finish. Usually `endedAt`, but a workout ended at its last set long before (`IdleFinish`)
    /// has an earlier `endedAt`; time windows run from this. Nil from a phone build that predates it.
    public let finishedAt: Date?

    public init(workoutId: UUID, endedAt: Date, finished: Bool, watchRecordsHealth: Bool, finishedAt: Date? = nil) {
        self.workoutId = workoutId
        self.endedAt = endedAt
        self.finished = finished
        self.watchRecordsHealth = watchRecordsHealth
        self.finishedAt = finishedAt
    }
}

/// Today's plan while no workout runs.
public struct WatchToday: Codable, Sendable, Equatable {
    public let title: String
    public let canStart: Bool

    public init(title: String, canStart: Bool) {
        self.title = title
        self.canStart = canStart
    }
}

/// Everything the watch shows, phone → watch. Latest wins (`sentAt`).
public struct WatchState: Codable, Sendable, Equatable {
    public let sentAt: Date
    public let workout: WatchWorkout?
    public let lastEnded: WatchEndedWorkout?
    public let today: WatchToday?
    /// Apple Health is on in the phone app.
    public let healthEnabled: Bool
    /// Workouts finished this week (Monday on), and the routines the watch can start (nil from an older phone).
    public let weekWorkouts: Int?
    public let routines: [WatchRoutine]?

    public init(sentAt: Date, workout: WatchWorkout?, lastEnded: WatchEndedWorkout?, today: WatchToday?,
                healthEnabled: Bool, weekWorkouts: Int? = nil, routines: [WatchRoutine]? = nil) {
        self.weekWorkouts = weekWorkouts
        self.routines = routines
        self.sentAt = sentAt
        self.workout = workout
        self.lastEnded = lastEnded
        self.today = today
        self.healthEnabled = healthEnabled
    }

    /// Same content, whenever it was sent (the phone only pushes real changes).
    public func hasSameContent(as other: WatchState) -> Bool {
        workout == other.workout && lastEnded == other.lastEnded && today == other.today
            && healthEnabled == other.healthEnabled && weekWorkouts == other.weekWorkouts
            && routines == other.routines
    }
}

public enum WatchDirection: String, Codable, Sendable {
    case previous, next
}

/// What the watch asks the phone to do. Workout actions name the workout, entry, set or rest they were made for, so the
/// phone ignores a stale one (a queued tap that arrives after things moved on).
public enum WatchAction: Codable, Sendable, Equatable {
    /// Complete `setId` (still the entry's next set) with `weight` (in `unit`) × `reps`.
    case logSet(workoutId: UUID, entryId: UUID, setId: UUID, weight: Double, unit: WatchWeightUnit, reps: Int)
    case extendRest(workoutId: UUID, entryId: UUID?, restStartedAt: Date, seconds: TimeInterval)
    case skipRest(workoutId: UUID, entryId: UUID?, restStartedAt: Date)
    /// Show the exercise before/after `fromEntryId` (only while that is the one the phone shows).
    case showExercise(workoutId: UUID, fromEntryId: UUID, direction: WatchDirection)
    /// Show this exercise (a tap in the watch's list of exercises).
    case showEntry(workoutId: UUID, entryId: UUID)
    /// Start today's planned workout (only when none is running).
    case startToday
    /// Start one of the owner's routines (only when none is running).
    case startRoutine(routineId: UUID)
    /// One more set for the exercise the watch shows.
    case addSet(workoutId: UUID, entryId: UUID)
    /// Pause or resume the workout clock.
    case togglePause(workoutId: UUID)
    /// Finish the workout: done sets are saved, undone ones dropped.
    case finish(workoutId: UUID)
    /// The watch's workout session runs for `workoutId` and would like to write the Health workout.
    case healthClaim(workoutId: UUID)
    /// The watch saved the Health workout for `workoutId`.
    case healthRecorded(workoutId: UUID, averageHeartRate: Double?, maxHeartRate: Double?)
    /// Send the current state now.
    case requestState
    /// The heart rate the watch measures now, for the phone's rest row (sent while the phone is reachable only).
    case heartRate(workoutId: UUID, bpm: Int)
    /// What the watch had for `setId` when it was logged: the reps it counted (`RepCounter`; nil when it counted
    /// none) and the reps the set was planned with. `onWatch`: logged with this watch's Log set; false when the watch
    /// only saw the set get done (logged on the phone). The phone keeps it for the motion export, so the counter can
    /// be tuned on the owner's own corrections (owner, 2026-12-10).
    case repCount(workoutId: UUID, setId: UUID, counted: Int?, planned: Int, onWatch: Bool)

    public var workoutId: UUID? {
        switch self {
        case .logSet(let id, _, _, _, _, _), .extendRest(let id, _, _, _), .skipRest(let id, _, _),
             .showExercise(let id, _, _), .healthClaim(let id), .healthRecorded(let id, _, _),
             .addSet(let id, _), .togglePause(let id), .finish(let id), .showEntry(let id, _),
             .heartRate(let id, _), .repCount(let id, _, _, _, _):
            id
        case .startToday, .startRoutine, .requestState:
            nil
        }
    }
}

/// One watch → phone message. `id` makes it idempotent: a command delivered twice (sendMessage whose reply was lost,
/// then its transferUserInfo fallback) is applied once.
public struct WatchCommand: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let issuedAt: Date
    public let action: WatchAction

    public init(id: UUID = UUID(), issuedAt: Date = Date(), action: WatchAction) {
        self.id = id
        self.issuedAt = issuedAt
        self.action = action
    }
}

/// WatchConnectivity payloads: `["v": version, "type": "state" | "command", "data": JSON]` (property-list values only).
public enum WatchEnvelope {
    public enum Decoded: Sendable, Equatable {
        case state(WatchState)
        case command(WatchCommand)
    }

    public enum DecodingError: Error, Equatable {
        case unsupportedVersion(Int)
        case malformed
    }

    static let versionKey = "v"
    static let typeKey = "type"
    static let dataKey = "data"

    public static func encode(_ state: WatchState) throws -> [String: Any] {
        [versionKey: WatchProtocol.version, typeKey: "state", dataKey: try JSONEncoder().encode(state)]
    }

    public static func encode(_ command: WatchCommand) throws -> [String: Any] {
        [versionKey: WatchProtocol.version, typeKey: "command", dataKey: try JSONEncoder().encode(command)]
    }

    public static func decode(_ payload: [String: Any]) throws -> Decoded {
        guard let version = payload[versionKey] as? Int else { throw DecodingError.malformed }
        guard version <= WatchProtocol.version else { throw DecodingError.unsupportedVersion(version) }
        guard let type = payload[typeKey] as? String, let data = payload[dataKey] as? Data else {
            throw DecodingError.malformed
        }
        switch type {
        case "state": return .state(try decode(WatchState.self, from: data))
        case "command": return .command(try decode(WatchCommand.self, from: data))
        default: throw DecodingError.malformed
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw DecodingError.malformed }
        return value
    }
}
