import Foundation

public enum ProgressionPolicy: String, Codable, Sendable, CaseIterable {
    case off, linear, greyskull, double, time

    /// The policy that makes sense for an exercise of `mode`: timed exercises progress by time (unless off), cardio
    /// has no load progression (its duration target is kept), rep exercises use the policy as is.
    public func effective(for mode: ExerciseMode) -> ProgressionPolicy {
        switch mode {
        case .reps: self
        case .time: self == .off ? .off : .time
        case .cardio: .off
        }
    }
}

/// One set of a routine item's set plan (`RoutineExercise.setPlan`): a warm-up or a working set with its own weight and
/// reps. The JSON contract of a `set-plan` change's `setPlan` (shared with the MCP server).
public struct PlannedSet: Codable, Sendable, Hashable {
    public let weightKg: Double
    /// The pound number `weightKg` was given as (`PoundWeight`); nil when none was. It never disagrees with `weightKg`:
    /// the init drops one that does.
    public let weightLb: Double?
    public let reps: Int
    public let warmup: Bool

    public init(weightKg: Double, weightLb: Double? = nil, reps: Int, warmup: Bool = false) {
        self.weightKg = weightKg
        self.weightLb = PoundWeight.agreeing(weightLb, kg: weightKg)
        self.reps = reps
        self.warmup = warmup
    }

    /// The weight as kg and pound number.
    public var weight: PoundWeight { PoundWeight(kg: weightKg, lb: weightLb) }

    enum CodingKeys: String, CodingKey {
        case weightKg, weightLb, reps, warmup
    }

    /// Decodes through the init: a missing `warmup` is a working set, and a `weightLb` that disagrees with `weightKg`
    /// is dropped.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            weightKg: try c.decode(Double.self, forKey: .weightKg),
            weightLb: try c.decodeIfPresent(Double.self, forKey: .weightLb),
            reps: try c.decode(Int.self, forKey: .reps),
            warmup: try c.decodeIfPresent(Bool.self, forKey: .warmup) ?? false
        )
    }
}

public struct RoutineExercise: Codable, Sendable, Identifiable, Hashable {
    public let id: UUID
    public let exerciseId: String
    public let sets: Int
    public let reps: Int
    public let repsMin: Int?
    public let sec: Int?
    public let weightKg: Double?
    /// The pound number `weightKg` was chosen as (`PoundWeight`); nil when none was given or there's no weight. It
    /// never disagrees with `weightKg`: the init drops one that does.
    public let weightLb: Double?
    public let mode: ExerciseMode
    public let policy: ProgressionPolicy?
    public let incKg: Double?
    public let supersetGroup: String?
    /// When `weightKg` was last set by the user or Claude; gates the `.planned` progression override.
    public let weightSetAt: Date?
    /// A weight settled up front, for today only: a shared workout's weight comes from this person's own plan and
    /// history. Never set on a routine's items.
    public let fixedWeightKg: Double?
    /// `fixedWeightKg`'s pound number, as `weightLb` is `weightKg`'s.
    public let fixedWeightLb: Double?
    /// The sets of the next session, one by one (warm-ups and working sets, each with its own weight and reps), as a
    /// `set-plan` change wrote them. The next workout starts with exactly these while they are newer than the
    /// exercise's last session (`setPlanAt`); after that session the app builds on what was logged, as always. Nil
    /// without one. Setting a new plan weight or set count drops it.
    public let setPlan: [PlannedSet]?
    /// When `setPlan` was written; nil without one.
    public let setPlanAt: Date?

    public init(id: UUID = UUID(), exerciseId: String, sets: Int, reps: Int, repsMin: Int? = nil, sec: Int? = nil,
                weightKg: Double? = nil, weightLb: Double? = nil, mode: ExerciseMode = .reps,
                policy: ProgressionPolicy? = nil, incKg: Double? = nil, supersetGroup: String? = nil,
                weightSetAt: Date? = nil, fixedWeightKg: Double? = nil, fixedWeightLb: Double? = nil,
                setPlan: [PlannedSet]? = nil, setPlanAt: Date? = nil) {
        self.id = id
        self.exerciseId = exerciseId
        self.sets = sets
        self.reps = reps
        self.repsMin = repsMin
        self.sec = sec
        self.weightKg = weightKg
        self.weightLb = PoundWeight.agreeing(weightLb, kg: weightKg)
        self.mode = mode
        self.policy = policy
        self.incKg = incKg
        self.supersetGroup = supersetGroup
        self.weightSetAt = weightSetAt
        self.fixedWeightKg = fixedWeightKg
        self.fixedWeightLb = PoundWeight.agreeing(fixedWeightLb, kg: fixedWeightKg)
        // A set plan and its date go together, and an empty plan is no plan.
        let plan = setPlan.flatMap { $0.isEmpty ? nil : $0 }
        self.setPlan = setPlanAt == nil ? nil : plan
        self.setPlanAt = plan == nil ? nil : setPlanAt
    }

    /// The planned weight as kg and pound number; nil with none planned.
    public var weight: PoundWeight? { weightKg.map { PoundWeight(kg: $0, lb: weightLb) } }

    /// The weight settled for today as kg and pound number; nil with none.
    public var fixedWeight: PoundWeight? { fixedWeightKg.map { PoundWeight(kg: $0, lb: fixedWeightLb) } }

    /// This item with a weight settled for today (nil clears it). Its pound number stays only while the kg does
    /// (`with(fixedWeight:)` sets both).
    public func with(fixedWeightKg: Double?) -> RoutineExercise {
        with(fixedWeight: fixedWeightKg.map { PoundWeight.replacing(fixedWeight, kg: $0) })
    }

    /// This item with a weight, kg and pound number, settled for today (nil clears it).
    public func with(fixedWeight: PoundWeight?) -> RoutineExercise {
        RoutineExercise(id: id, exerciseId: exerciseId, sets: sets, reps: reps, repsMin: repsMin, sec: sec,
                        weightKg: weightKg, weightLb: weightLb, mode: mode, policy: policy, incKg: incKg,
                        supersetGroup: supersetGroup, weightSetAt: weightSetAt, fixedWeightKg: fixedWeight?.kg,
                        fixedWeightLb: fixedWeight?.lb, setPlan: setPlan, setPlanAt: setPlanAt)
    }

    /// This item with a new planned weight, stamped `date` so progression uses it next session. Its pound number stays
    /// only while the kg does (`with(weight:setAt:)` sets both).
    public func with(weightKg: Double, setAt date: Date) -> RoutineExercise {
        with(weight: PoundWeight.replacing(weight, kg: weightKg), setAt: date)
    }

    /// This item with a new planned weight, kg and pound number, stamped `date` as `with(weightKg:setAt:)`. A set plan
    /// is dropped: it was written for the old weight.
    public func with(weight: PoundWeight, setAt date: Date) -> RoutineExercise {
        RoutineExercise(id: id, exerciseId: exerciseId, sets: sets, reps: reps, repsMin: repsMin, sec: sec,
                        weightKg: weight.kg, weightLb: weight.lb, mode: mode, policy: policy, incKg: incKg,
                        supersetGroup: supersetGroup, weightSetAt: date, fixedWeightKg: fixedWeightKg,
                        fixedWeightLb: fixedWeightLb)
    }

    enum CodingKeys: String, CodingKey {
        case id, exerciseId, sets, reps, repsMin, sec, weightKg, weightLb, mode, policy, incKg, supersetGroup
        case weightSetAt, fixedWeightKg, fixedWeightLb, setPlan, setPlanAt
    }

    /// Older payloads without a field get the init's default; pound numbers that disagree with their kg are dropped.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            exerciseId: try c.decode(String.self, forKey: .exerciseId),
            sets: try c.decode(Int.self, forKey: .sets),
            reps: try c.decode(Int.self, forKey: .reps),
            repsMin: try c.decodeIfPresent(Int.self, forKey: .repsMin),
            sec: try c.decodeIfPresent(Int.self, forKey: .sec),
            weightKg: try c.decodeIfPresent(Double.self, forKey: .weightKg),
            weightLb: try c.decodeIfPresent(Double.self, forKey: .weightLb),
            mode: try c.decodeIfPresent(ExerciseMode.self, forKey: .mode) ?? .reps,
            policy: try c.decodeIfPresent(ProgressionPolicy.self, forKey: .policy),
            incKg: try c.decodeIfPresent(Double.self, forKey: .incKg),
            supersetGroup: try c.decodeIfPresent(String.self, forKey: .supersetGroup),
            weightSetAt: try c.decodeIfPresent(Date.self, forKey: .weightSetAt),
            fixedWeightKg: try c.decodeIfPresent(Double.self, forKey: .fixedWeightKg),
            fixedWeightLb: try c.decodeIfPresent(Double.self, forKey: .fixedWeightLb),
            setPlan: try c.decodeIfPresent([PlannedSet].self, forKey: .setPlan),
            setPlanAt: try c.decodeIfPresent(Date.self, forKey: .setPlanAt)
        )
    }
}

public struct Routine: Codable, Sendable, Identifiable, Hashable {
    public let id: UUID
    public let name: String
    public let emoji: String?
    public let policy: ProgressionPolicy
    public let paused: Bool
    public let exercises: [RoutineExercise]

    public init(id: UUID = UUID(), name: String, emoji: String? = nil, policy: ProgressionPolicy = .double,
                paused: Bool = false, exercises: [RoutineExercise] = []) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.policy = policy
        self.paused = paused
        self.exercises = exercises
    }

    enum CodingKeys: String, CodingKey {
        case id, name, emoji, policy, paused, exercises
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            name: try c.decode(String.self, forKey: .name),
            emoji: try c.decodeIfPresent(String.self, forKey: .emoji),
            policy: try c.decodeIfPresent(ProgressionPolicy.self, forKey: .policy) ?? .double,
            paused: try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false,
            exercises: try c.decodeIfPresent([RoutineExercise].self, forKey: .exercises) ?? []
        )
    }
}
