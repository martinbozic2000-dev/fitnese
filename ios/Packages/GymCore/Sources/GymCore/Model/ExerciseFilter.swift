import Foundation

/// What an exercise is done with, as the Library's filter groups it (owner, 2026-12-03: pick biceps, then cables or a
/// machine). Read from the library's free-text `equipment` ("leverage machine", "ez barbell", …).
public enum ExerciseGear: String, CaseIterable, Sendable, Identifiable {
    case machine, cable, barbell, dumbbell, bodyweight, band, kettlebell, other

    public var id: String { rawValue }

    /// The Library chip's Slovenian name.
    public var nameSl: String {
        switch self {
        case .machine: "Naprava"
        case .cable: "Kabli"
        case .barbell: "Drog"
        case .dumbbell: "Ročke"
        case .bodyweight: "Lastna teža"
        case .band: "Elastika"
        case .kettlebell: "Kettlebell"
        case .other: "Drugo"
        }
    }

    /// "cable" → cable; "leverage machine", "smith machine", "sled machine" → machine; "barbell", "ez barbell",
    /// "olympic barbell", "trap bar" → barbell; "dumbbell"; "body weight", "weighted", "assisted" → bodyweight; any
    /// band; "kettlebell"; the rest (balls, rollers, cardio machines) → other.
    public static func of(_ equipment: String) -> ExerciseGear {
        let e = equipment.lowercased()
        if e.contains("cable") { return .cable }
        if ["ergometer", "skierg", "stationary", "elliptical", "stepmill"].contains(where: e.contains) { return .other }
        if e.contains("machine") || e.contains("smith") || e.contains("lever") { return .machine }
        if e.contains("dumbbell") { return .dumbbell }
        if e.contains("barbell") || e.contains("trap bar") { return .barbell }
        if e.contains("kettlebell") { return .kettlebell }
        if e.contains("band") { return .band }
        if e == "body weight" || e == "bodyweight" || e == "weighted" || e == "assisted" { return .bodyweight }
        return .other
    }
}

/// The Library's muscle and gear filters.
public enum ExerciseFilter {
    /// The groups an exercise works as its target (not its secondary muscles): "biceps" lists curls, not rows.
    public static func primaryGroups(_ exercise: Exercise) -> Set<MuscleGroup> {
        Set(MuscleTaxonomy.contributions(for: exercise).filter(\.isPrimary).map(\.group))
    }

    public static func matches(_ exercise: Exercise, muscle: MuscleGroup?, gear: ExerciseGear?) -> Bool {
        if let gear, ExerciseGear.of(exercise.equipment) != gear { return false }
        if let muscle, !primaryGroups(exercise).contains(muscle) { return false }
        return true
    }

    /// `exercises` that pass both filters, in their order.
    public static func apply(_ exercises: [Exercise], muscle: MuscleGroup?, gear: ExerciseGear?) -> [Exercise] {
        guard muscle != nil || gear != nil else { return exercises }
        return exercises.filter { matches($0, muscle: muscle, gear: gear) }
    }

    /// How many of `exercises` each muscle (as a target) and each gear have, for hiding empty chips.
    public static func counts(_ exercises: [Exercise]) -> (muscles: [MuscleGroup: Int], gear: [ExerciseGear: Int]) {
        var muscles: [MuscleGroup: Int] = [:]
        var gear: [ExerciseGear: Int] = [:]
        for exercise in exercises {
            for group in primaryGroups(exercise) { muscles[group, default: 0] += 1 }
            gear[ExerciseGear.of(exercise.equipment), default: 0] += 1
        }
        return (muscles, gear)
    }
}
