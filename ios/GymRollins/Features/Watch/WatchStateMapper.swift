import Foundation
import GymCore
import GymData
import GymWatchLink

/// What the Apple Watch shows for the in-progress workout (plan 17). The labels, ids and "next set" rules are the Live
/// Activity's (`WorkoutActivityContent`), so the lock screen and the wrist always agree.
enum WatchStateMapper {
    /// Nil when no workout is in progress (none, finished, or abandoned).
    @MainActor
    static func workout(session: WorkoutSession?, now: Date, profile: Profile, exercise: (String) -> Exercise?,
                        watchRecordsHealth: (UUID) -> Bool,
                        motions: (String) -> [MotionSignature] = { _ in [] }) -> WatchWorkout? {
        guard let session, !session.isAbandoned else { return nil }
        let workout = session.workout
        guard let content = WorkoutActivityContent.state(workout: workout, currentEntryId: session.currentEntryId,
                                                          rest: session.rest, now: now, unit: profile.unit,
                                                          exercise: exercise) else { return nil }
        let next = nextSet(content, workout: workout, profile: profile, exercise: exercise)
        // The session's rest also once it has run out: the watch counts the overtime ("+0:20") until the next set or
        // Skip, like the phone. (The Live Activity's content drops a finished rest; the watch must not, or its rest
        // vanished at the first state sent after the end.)
        let rest = session.rest.map { WatchRest(startedAt: $0.startedAt, endsAt: $0.endsAt) }
        let shown = content.entryId
        let shownIndex = shown.flatMap { id in workout.entries.firstIndex { $0.id == id } }
        let shownEntry = shownIndex.map { workout.entries[$0] }
        let shownExercise = shownEntry.flatMap { exercise($0.exerciseId) }
        return WatchWorkout(
            id: workout.id, name: workout.name, startedAt: session.clock.startedAt,
            pausedSeconds: session.clock.pausedSeconds, pausedAt: session.clock.pausedAt, next: next,
            status: content.setLabel, rest: rest,
            hasPrevious: shown.flatMap { WorkoutActivityContent.neighbor(of: $0, step: .previous, in: workout) } != nil,
            hasNext: shown.flatMap { WorkoutActivityContent.neighbor(of: $0, step: .next, in: workout) } != nil,
            watchRecordsHealth: watchRecordsHealth(workout.id),
            exerciseName: shownEntry.map { DisplayName.of(shownExercise?.name ?? $0.exerciseId) },
            sets: shownEntry.map { rows($0, exercise: shownExercise, unit: profile.unit) },
            exerciseNumber: shownIndex.map { $0 + 1 }, exerciseCount: workout.entries.count,
            liftedTotal: liftedTotal(workout, unit: profile.unit), unit: watchUnit(profile.unit),
            exercises: workout.entries.map { entry in
                WatchExerciseRow(id: entry.id,
                                 name: DisplayName.of(exercise(entry.exerciseId)?.name ?? entry.exerciseId),
                                 doneSets: entry.sets.filter(\.done).count, totalSets: entry.sets.count)
            },
            shownEntryId: shown, motions: exerciseMotions(workout, motions: motions))
    }

    /// The workout's exercises the watch can tell by their motion; nil when none are known.
    private static func exerciseMotions(_ workout: Workout,
                                        motions: (String) -> [MotionSignature]) -> [WatchExerciseMotion]? {
        let known = workout.entries.compactMap { entry -> WatchExerciseMotion? in
            let signatures = motions(entry.exerciseId)
            return signatures.isEmpty ? nil : WatchExerciseMotion(id: entry.id, signatures: signatures)
        }
        return known.isEmpty ? nil : known
    }

    /// The shown exercise's sets for the watch's list: "WU" / "1" / "D" / "CD", "8 × 100 kg", done.
    static func rows(_ entry: WorkoutEntry, exercise: Exercise?, unit: WeightUnit) -> [WatchSetRow] {
        let ordinals = SetOrdinal.ordinals(for: entry.sets)
        let mode = SetFieldFormat.mode(exercise: exercise, sets: entry.sets)
        return entry.sets.enumerated().map { index, set in
            WatchSetRow(id: set.id, label: ordinals[index].badge,
                        detail: detail(set, mode: mode, unit: unit), done: set.done,
                        effort: watchEffort(EffortTarget.of(set, exercise: exercise, mode: mode)))
        }
    }

    private static func detail(_ set: WorkoutSet, mode: ExerciseMode, unit: WeightUnit) -> String {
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

    /// Weight × reps of every done set, in `unit` (Motra's "Total KG lifted").
    static func liftedTotal(_ workout: Workout, unit: WeightUnit) -> Double {
        workout.entries.flatMap(\.sets).filter(\.done)
            .reduce(0) { $0 + $1.weight.value(in: unit) * Double($1.reps) }
    }

    /// The Digital Crown's grid for `exercise`: the barbell (plates) or dumbbell/machine increment, in the user's unit.
    static func grid(for exercise: Exercise?, profile: Profile) -> WatchLoadGrid {
        let rounder = LoadRounding.rounder(for: exercise, profile: profile)
        let unit = watchUnit(profile.unit)
        guard rounder.unit == profile.unit else {
            let step = UnitConverter.fromKg(UnitConverter.toKg(rounder.step, from: rounder.unit), to: profile.unit)
            return WatchLoadGrid(unit: unit, step: step, offset: 0)
        }
        return WatchLoadGrid(unit: unit, step: rounder.step, offset: rounder.offset)
    }

    /// The weight to log for one the watch sent. Unchanged from the plan (the watch shows the planned weight in the
    /// user's unit, possibly off the grid) keeps the planned weight exactly, kg and pound number, so a round trip never
    /// drifts. A new one is what was set on the crown: in lb that number is its pound number (plan 38).
    static func loggedWeight(weight: Double, unit: WatchWeightUnit, planned: PoundWeight) -> PoundWeight {
        let appUnit = weightUnit(unit)
        if abs(planned.value(in: appUnit) - weight) < 0.001 { return planned }
        return PoundWeight.entered(weight, unit: appUnit)
    }

    static func watchUnit(_ unit: WeightUnit) -> WatchWeightUnit { unit == .kg ? .kg : .lb }
    static func weightUnit(_ unit: WatchWeightUnit) -> WeightUnit { unit == .kg ? .kg : .lb }

    private static func nextSet(_ content: WorkoutActivityAttributes.ContentState, workout: Workout, profile: Profile,
                                exercise: (String) -> Exercise?) -> WatchNextSet? {
        guard let entryId = content.entryId, let setId = content.setId,
              let entry = workout.entries.first(where: { $0.id == entryId }),
              let set = entry.sets.first(where: { $0.id == setId }) else { return nil }
        let shown = exercise(entry.exerciseId)
        let mode = SetFieldFormat.mode(exercise: shown, sets: entry.sets)
        return WatchNextSet(entryId: entryId, setId: setId, exerciseName: content.exerciseName,
                            setLabel: content.setLabel, setDetail: content.setDetail, canLog: content.canLogSet,
                            weight: set.weight.value(in: profile.unit), reps: set.reps,
                            grid: grid(for: shown, profile: profile),
                            effort: watchEffort(EffortTarget.of(set, exercise: shown, mode: mode)))
    }

    static func watchEffort(_ target: EffortTarget?) -> WatchEffort? {
        switch target {
        case .failure: .failure
        case .reserve: .reserve
        case nil: nil
        }
    }
}
