import Foundation

/// What a saved workout's detail shows before it is started (Motra): about how long it takes, the muscles it works,
/// the equipment it needs and how its volume went in the workouts done from it.
public enum RoutineSummary {
    /// Seconds a rep set takes when the plan gives no time.
    public static let setSeconds = 40
    /// Changing to the next exercise (setting up, walking over).
    public static let changeSeconds = 60

    /// About how many minutes the workout takes: each set's time, the exercise's rest between its sets (`restSec`),
    /// a minute to change exercise. Rounded to five minutes, at least five.
    public static func estimatedMinutes(_ routine: Routine, restSec: (RoutineExercise) -> Int) -> Int {
        guard !routine.exercises.isEmpty else { return 0 }
        let seconds = routine.exercises.reduce(0) { total, item in
            let sets = max(item.sets, 1)
            let work = sets * (item.sec ?? setSeconds)
            let rests = (sets - 1) * max(restSec(item), 0)
            return total + work + rests
        } + (routine.exercises.count - 1) * changeSeconds
        let minutes = Double(seconds) / 60
        return max(5, Int((minutes / 5).rounded()) * 5)
    }

    /// A helper muscle is shown when its work over the whole routine is at least this share of the most-worked
    /// muscle's.
    public static let helperShare = 0.3

    /// Muscle groups the workout trains, read the way the recovery reads them (`MuscleInvolvement`: the exercise as
    /// a movement, so a leg press is quads and a custom exercise has helpers too).
    /// - primary: every muscle some exercise is for.
    /// - secondary: a helper only when it does real work over the whole routine: its sets × weight add up to at
    ///   least `helperShare` of the most-worked muscle's. Listing every helper of every exercise coloured the upper
    ///   back and the chest on an arms-and-shoulders day, for two sets of rear-delt rows and a JM press (owner,
    ///   2026-12-04).
    public static func muscles(_ routine: Routine,
                               exercise: (String) -> Exercise?) -> (primary: Set<MuscleGroup>, secondary: Set<MuscleGroup>) {
        var primary = Set<MuscleGroup>()
        var load: [MuscleGroup: Double] = [:]
        for item in routine.exercises {
            guard let found = exercise(item.exerciseId) else { continue }
            let sets = Double(max(1, item.sets))
            for part in MuscleInvolvement.of(found) {
                load[part.group, default: 0] += sets * part.weight
                if part.isPrimary { primary.insert(part.group) }
            }
        }
        guard let top = load.values.max(), top > 0 else { return (primary, []) }
        let helpers = load.filter { !primary.contains($0.key) && $0.value >= helperShare * top }.keys
        return (primary, Set(helpers))
    }

    /// The equipment the exercises use, each once, in the order the exercises come; bodyweight left out.
    public static func equipment(_ routine: Routine, exercise: (String) -> Exercise?) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in routine.exercises {
            guard let name = exercise(item.exerciseId)?.equipment.trimmingCharacters(in: .whitespaces),
                  !name.isEmpty, name.lowercased() != "body weight" else { continue }
            if seen.insert(name.lowercased()).inserted { out.append(name) }
        }
        return out
    }

    /// One point per finished workout done from the routine, oldest first: its date and volume (working sets,
    /// weight × reps × multiplier). The last `limit`.
    public static func volumes(_ workouts: [Workout], routineId: UUID, limit: Int = 12) -> [(date: Date, kg: Double)] {
        let done = workouts
            .filter { $0.routineId == routineId && $0.endedAt != nil }
            .sorted { $0.startedAt < $1.startedAt }
            .suffix(limit)
        return done.map { (date: $0.startedAt, kg: WorkoutMetrics.volumeKg($0)) }
    }
}
