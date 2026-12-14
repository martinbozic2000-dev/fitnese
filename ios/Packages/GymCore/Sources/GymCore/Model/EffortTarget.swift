import Foundation

/// How hard a set is meant to be, shown next to its planned reps (owner, 2026-12-14: "an icon so I know when it's to
/// failure" — after a workout where the last set of several exercises beat the first at the same weight, i.e. the
/// first ones had reps left). The planned reps are a target; this says where the set ends.
///
/// - Working sets and drop sets: to failure (the owner's own rule: nearly every working set goes to failure; `HardSets`
///   already assumes RIR 0 for them).
/// - Exception: heavy barbell hinges and squats (barbell deadlift / RDL / squat / good morning / clean / snatch) leave
///   1–2 reps: there the last reps fail on the lower back and technique first, not on the target muscle.
/// - Warm-ups and cool-downs: no target (no icon).
public enum EffortTarget: String, Codable, Sendable, Equatable {
    /// Until no further full rep is possible ("do odpovedi").
    case failure
    /// Stop with 1–2 reps left ("1–2 v rezervi").
    case reserve

    /// Short label for the icon's text and VoiceOver.
    public var title: String {
        switch self {
        case .failure: "do odpovedi"
        case .reserve: "1–2 v rezervi"
        }
    }

    /// SF Symbol for the target.
    public var symbol: String {
        switch self {
        case .failure: "flame.fill"
        case .reserve: "shield.lefthalf.filled"
        }
    }

    /// The target for a set of `exercise`; nil for warm-ups, cool-downs and timed / cardio exercises.
    public static func of(_ set: WorkoutSet, exercise: Exercise?, mode: ExerciseMode) -> EffortTarget? {
        guard mode == .reps else { return nil }
        switch set.kind {
        case .warmup, .cooldown: return nil
        case .drop: return .failure
        case .working: return keepsReserve(exercise) ? .reserve : .failure
        }
    }

    /// Barbell hinge / squat patterns, where failure is a technique and lower-back risk rather than a muscle stimulus.
    static func keepsReserve(_ exercise: Exercise?) -> Bool {
        guard let exercise, exercise.equipment.lowercased() == "barbell" else { return false }
        let name = exercise.name.lowercased()
        return riskyPatterns.contains { name.contains($0) }
    }

    static let riskyPatterns = ["deadlift", "squat", "good morning", "clean", "snatch"]
}
