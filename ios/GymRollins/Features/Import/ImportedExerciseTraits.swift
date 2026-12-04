import GymCore

/// Best-effort body part / target muscle / equipment / mode for a custom exercise created from an imported name.
/// Nothing in the app edits them afterwards, and the muscle figures, the recovery and the insights all read the
/// target, so the muscle comes from `CustomExerciseTraits`' rules, not from one keyword.
enum ImportedExerciseTraits {
    /// Cardio when any set carries a duration or distance and no reps (e.g. Swimming), otherwise weight × reps.
    static func mode(for sets: [ImportedSet]) -> ExerciseMode {
        sets.contains { ($0.durationSec != nil || $0.distanceM != nil) && $0.reps == 0 } ? .cardio : .reps
    }

    private static let equipmentKeywords: [(String, String)] = [
        ("handle band", "band"), ("band", "band"), ("barbell", "barbell"), ("ez bar", "ez barbell"),
        ("dumbbell", "dumbbell"), ("kettlebell", "kettlebell"), ("cable", "cable"), ("smith", "smith machine"),
        ("machine", "leverage machine")
    ]

    static func equipment(for name: String) -> String {
        match(name, in: equipmentKeywords) ?? "body weight"
    }

    /// The body part and the target muscle the name says (`CustomExerciseTraits`).
    static func muscles(for name: String) -> CustomExerciseTraits.Muscles {
        CustomExerciseTraits.muscles(for: name)
    }

    static func bodyPart(for name: String) -> String {
        muscles(for: name).bodyPart
    }

    private static func match(_ name: String, in table: [(String, String)]) -> String? {
        let normalized = " " + ExerciseMatcher.normalize(name) + " "
        return table.first { normalized.contains(" " + $0.0) }?.1
    }
}
