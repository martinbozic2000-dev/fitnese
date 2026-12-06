import Foundation
import GymCore
import GymData

/// `public.routines`; the routine's exercises travel as the `exercises` jsonb array (aggregate sync).
public struct RoutineDTO: Codable, Sendable, Equatable, ServerStamped {
    public let id: UUID
    public let name: String
    public let emoji: String?
    public let policy: String
    public let position: Int
    public let paused: Bool
    public let exercises: [RoutineExerciseDTO]
    public let clientUpdatedAt: Date
    public let deletedAt: Date?
    public var updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, name, emoji, policy, position, paused, exercises
        case clientUpdatedAt = "client_updated_at", deletedAt = "deleted_at", updatedAt = "updated_at"
    }

    public init(_ row: SyncRow<RoutineSnapshot>) {
        let r = row.value.routine
        id = r.id
        name = r.name
        emoji = r.emoji
        policy = r.policy.rawValue
        position = row.value.position
        paused = r.paused
        exercises = r.exercises.enumerated().map { RoutineExerciseDTO($1, position: $0) }
        clientUpdatedAt = row.clientUpdatedAt
        deletedAt = row.deletedAt
        updatedAt = row.serverUpdatedAt
    }

    public func toDomain() -> SyncRow<RoutineSnapshot> {
        let routine = Routine(id: id, name: name, emoji: emoji, policy: ProgressionPolicy(rawValue: policy) ?? .double,
                              paused: paused, exercises: exercises.sorted { $0.position < $1.position }.map(\.domain))
        return SyncRow(value: RoutineSnapshot(routine: routine, position: position), clientUpdatedAt: clientUpdatedAt,
                       deletedAt: deletedAt, serverUpdatedAt: updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(emoji, forKey: .emoji)
        try c.encode(policy, forKey: .policy)
        try c.encode(position, forKey: .position)
        try c.encode(paused, forKey: .paused)
        try c.encode(exercises, forKey: .exercises)
        try c.encode(clientUpdatedAt, forKey: .clientUpdatedAt)
        try c.encode(deletedAt, forKey: .deletedAt)
    }
}

/// One set of a routine item's set plan (`set_plan`), with a workout set's short keys.
public struct PlannedSetDTO: Codable, Sendable, Equatable {
    public let weightKg: Double
    /// The weight's pound number: sent only when there is one.
    public let weightLb: Double?
    public let reps: Int
    public let warmup: Bool

    enum CodingKeys: String, CodingKey {
        case reps = "r", warmup
        case weightKg = "w_kg", weightLb = "w_lb"
    }

    public init(_ set: PlannedSet) {
        weightKg = set.weightKg
        weightLb = set.weightLb
        reps = set.reps
        warmup = set.warmup
    }

    /// A row without `warmup` is a working set.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        weightKg = try c.decode(Double.self, forKey: .weightKg)
        weightLb = try c.decodeIfPresent(Double.self, forKey: .weightLb)
        reps = try c.decode(Int.self, forKey: .reps)
        warmup = try c.decodeIfPresent(Bool.self, forKey: .warmup) ?? false
    }

    /// The planned set; a `w_lb` that disagrees with `w_kg` is dropped (`PlannedSet`'s init).
    public var domain: PlannedSet {
        PlannedSet(weightKg: weightKg, weightLb: weightLb, reps: reps, warmup: warmup)
    }
}

/// One element of `routines.exercises` (spec §4 shape, plus `weight_set_at`, `weight_lb` and the set plan).
public struct RoutineExerciseDTO: Codable, Sendable, Equatable {
    public let id: UUID
    public let exerciseId: String
    public let position: Int
    public let sets: Int
    public let reps: Int
    public let repsMin: Int?
    public let sec: Int?
    public let weightKg: Double?
    /// The plan weight's pound number (`weight_lb`, plan 38): sent only when there is one; nil from rows without it.
    public let weightLb: Double?
    public let mode: String
    public let prog: String?
    public let incKg: Double?
    public let sg: String?
    public let weightSetAt: Date?
    /// The next session's sets one by one (`set_plan`) and when they were written (`set_plan_at`): sent only when the
    /// item has a set plan; nil from rows without one.
    public let setPlan: [PlannedSetDTO]?
    public let setPlanAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, position, sets, reps, sec, mode, prog, sg
        case exerciseId = "exercise_id", repsMin = "reps_min", weightKg = "weight_kg", weightLb = "weight_lb"
        case incKg = "inc_kg", weightSetAt = "weight_set_at", setPlan = "set_plan", setPlanAt = "set_plan_at"
    }

    public init(_ e: RoutineExercise, position: Int) {
        id = e.id
        exerciseId = e.exerciseId
        self.position = position
        sets = e.sets
        reps = e.reps
        repsMin = e.repsMin
        sec = e.sec
        weightKg = e.weightKg
        weightLb = e.weightLb
        mode = e.mode.rawValue
        prog = e.policy?.rawValue
        incKg = e.incKg
        sg = e.supersetGroup
        weightSetAt = e.weightSetAt
        setPlan = e.setPlan?.map { PlannedSetDTO($0) }
        setPlanAt = e.setPlanAt
    }

    /// The plan item; a `weight_lb` that disagrees with `weight_kg` is dropped (`RoutineExercise`'s init).
    public var domain: RoutineExercise {
        RoutineExercise(id: id, exerciseId: exerciseId, sets: sets, reps: reps, repsMin: repsMin, sec: sec,
                        weightKg: weightKg, weightLb: weightLb, mode: ExerciseMode(rawValue: mode) ?? .reps,
                        policy: prog.flatMap(ProgressionPolicy.init(rawValue:)), incKg: incKg, supersetGroup: sg,
                        weightSetAt: weightSetAt, setPlan: setPlan?.map(\.domain), setPlanAt: setPlanAt)
    }
}
