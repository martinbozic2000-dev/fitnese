import Foundation
import GymCore

/// The minimized workout on the home screen (Motra): "Bench Press · Naslednja: 8 × 15 kg". Pure, for testing.
enum MiniWorkoutText {
    /// The exercise being done and its next set; the exercise alone once its sets are done, "Trening" without one.
    static func line(workout: Workout, currentEntryId: UUID?, exercise: (String) -> Exercise?,
                     unit: WeightUnit) -> String {
        let entry = currentEntryId.flatMap { id in workout.entries.first { $0.id == id } }
            ?? workout.entriesWithUndoneSets.first
        guard let entry else { return "Trening" }
        let item = exercise(entry.exerciseId)
        let name = DisplayName.of(item?.name ?? entry.exerciseId)
        guard let next = entry.sets.first(where: { !$0.done }) else { return name }
        let mode = SetFieldFormat.mode(exercise: item, sets: entry.sets)
        return "\(name) \u{00B7} Naslednja: \(nextSet(next, mode: mode, unit: unit))"
    }

    /// "8 × 15 kg", "8 pon." without a weight, "45 s", "20 min".
    static func nextSet(_ set: WorkoutSet, mode: ExerciseMode, unit: WeightUnit) -> String {
        switch mode {
        case .reps:
            guard set.weightKg > 0 else { return "\(set.reps) pon." }
            let load = WeightFormatter.format(kg: set.weightKg, lb: set.weightLb, unit: unit, includeSecondary: false)
            return "\(set.reps) \u{00D7} \(load)"
        case .time:
            return "\(set.sec ?? 0) s"
        case .cardio:
            return "\(SetFieldFormat.display(.minutes(set.id), set: set, unit: unit)) min"
        }
    }
}
