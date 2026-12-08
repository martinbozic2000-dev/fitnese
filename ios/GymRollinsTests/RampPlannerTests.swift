import Foundation
import GymCore
import GymData
import Testing
@testable import GymRollins

/// A workout starts each reps exercise from its last session (the owner's ramp), one step heavier once the top set
/// reached 10 reps; the routine's own weight wins when it was set after that session.
@Suite struct RampPlannerTests {
    private let pulldown = Exercise(id: "0198", name: "cable pulldown", bodyPart: "back", equipment: "cable",
                                    target: "lats")
    private let item = RoutineExercise(exerciseId: "0198", sets: 3, reps: 12, repsMin: 8, weightKg: 85)

    private func last(_ sets: [(Double, Int)], date: Date = Date(timeIntervalSince1970: 1_000))
        -> (date: Date, entry: WorkoutEntry) {
        (date: date, entry: WorkoutEntry(exerciseId: "0198",
                            sets: sets.map { WorkoutSet(weightKg: $0.0, reps: $0.1, done: true) }))
    }

    @Test func tenOnTheTopSetAddsFiveToEverySet() {
        let entry = SessionPlanner.entry(for: item, policy: .double, profile: Profile(), exercise: pulldown,
                                         history: [], last: last([(75, 10), (85, 9), (90, 10)]))
        #expect(entry.sets.map(\.weightKg) == [80, 90, 95])
        #expect(entry.sets.allSatisfy { !$0.done })
    }

    @Test func belowTenKeepsTheLastSessionsWeights() {
        let entry = SessionPlanner.entry(for: item, policy: .double, profile: Profile(), exercise: pulldown,
                                         history: [], last: last([(70, 9), (75, 8), (80, 9)]))
        #expect(entry.sets.map(\.weightKg) == [70, 75, 80])
        #expect(entry.sets.map(\.reps) == [9, 8, 9])
    }

    @Test func aRoutineWeightSetAfterTheLastSessionWins() {
        let set = RoutineExercise(exerciseId: "0198", sets: 3, reps: 12, repsMin: 8, weightKg: 100,
                                  weightSetAt: Date(timeIntervalSince1970: 2_000))
        let entry = SessionPlanner.entry(for: set, policy: .double, profile: Profile(), exercise: pulldown,
                                         history: [], last: last([(70, 10), (75, 10), (80, 10)]))
        #expect(entry.sets.allSatisfy { $0.weightKg == 100 })
    }

    /// The same weight written again after the last session is no new plan: the session's shape is kept.
    @Test func theSameRoutineWeightSetAfterTheLastSessionKeepsItsShape() {
        let set = RoutineExercise(exerciseId: "0198", sets: 3, reps: 12, repsMin: 8, weightKg: 80,
                                  weightSetAt: Date(timeIntervalSince1970: 2_000))
        let entry = SessionPlanner.entry(for: set, policy: .double, profile: Profile(), exercise: pulldown,
                                         history: [], last: last([(70, 9), (75, 8), (80, 9)]))
        #expect(entry.sets.map(\.weightKg) == [70, 75, 80])
        #expect(entry.sets.map(\.reps) == [9, 8, 9])
    }

    /// Several sets at the top weight: the best one decides, and the exercise's own step is used.
    @Test func theBestSetAtTheTopWeightDecidesAndTheOwnStepIsUsed() {
        let own = RoutineExercise(exerciseId: "0198", sets: 3, reps: 12, repsMin: 8, weightKg: 85, incKg: 10)
        let entry = SessionPlanner.entry(for: own, policy: .double, profile: Profile(), exercise: pulldown,
                                         history: [], last: last([(75, 10), (85, 10), (85, 8)]))
        #expect(entry.sets.map(\.weightKg) == [85, 95, 95])
    }

    // MARK: Set plan (a set-plan change: the next session's sets one by one)

    private let setPlan = [
        PlannedSet(weightKg: 40, reps: 8, warmup: true), PlannedSet(weightKg: 100, reps: 8),
        PlannedSet(weightKg: 80, reps: 10),
    ]

    private func planned(at seconds: TimeInterval) -> RoutineExercise {
        RoutineExercise(exerciseId: "0198", sets: 2, reps: 12, repsMin: 8, weightKg: 100,
                        weightSetAt: Date(timeIntervalSince1970: seconds), setPlan: setPlan,
                        setPlanAt: Date(timeIntervalSince1970: seconds))
    }

    @Test func aSetPlanNewerThanTheLastSessionIsTheNextSession() {
        let entry = SessionPlanner.entry(for: planned(at: 2_000), policy: .double, profile: Profile(),
                                         exercise: pulldown, history: [], last: last([(70, 10), (75, 10), (80, 10)]))
        #expect(entry.sets.map(\.weightKg) == [40, 100, 80])
        #expect(entry.sets.map(\.reps) == [8, 8, 10])
        #expect(entry.sets.map(\.warmup) == [true, false, false])
        #expect(entry.sets.allSatisfy { !$0.done })
    }

    @Test func aSetPlanIsTheFirstSessionOfAnExerciseWithoutHistory() {
        let entry = SessionPlanner.entry(for: planned(at: 2_000), policy: .double, profile: Profile(),
                                         exercise: pulldown, history: [])
        #expect(entry.sets.map(\.weightKg) == [40, 100, 80])
        #expect(entry.sets.map(\.warmup) == [true, false, false])
    }

    /// The session done from the plan (the top set first) is what the next one is built from: the same shape, one step
    /// heavier once the top set reached 10 reps, the warm-up as it was.
    @Test func aSessionLoggedAfterTheSetPlanTakesOver() {
        let done = (date: Date(timeIntervalSince1970: 3_000), entry: WorkoutEntry(exerciseId: "0198", sets: [
            WorkoutSet(weightKg: 40, reps: 8, done: true, warmup: true),
            WorkoutSet(weightKg: 100, reps: 10, done: true), WorkoutSet(weightKg: 80, reps: 12, done: true),
        ]))
        let entry = SessionPlanner.entry(for: planned(at: 2_000), policy: .double, profile: Profile(),
                                         exercise: pulldown, history: [], last: done)
        #expect(entry.sets.map(\.weightKg) == [40, 105, 85])
        #expect(entry.sets.map(\.warmup) == [true, false, false])
    }

    @Test func aSessionInTheHistoryAfterTheSetPlanRetiresItToo() {
        let history = [SessionResult(date: Date(timeIntervalSince1970: 3_000), weightKg: 100, reps: [10, 12])]
        #expect(SessionPlanner.plannedSets(item: planned(at: 2_000), history: history, last: nil) == nil)
        #expect(SessionPlanner.plannedSets(item: planned(at: 4_000), history: history, last: nil)?.count == 3)
    }

    @Test func aSetPlanIsNotUsedForATimedExerciseOrAWeightFixedForToday() {
        let timed = RoutineExercise(exerciseId: "0198", sets: 2, reps: 1, sec: 60, mode: .time, setPlan: setPlan,
                                    setPlanAt: Date(timeIntervalSince1970: 2_000))
        #expect(SessionPlanner.plannedSets(item: timed, history: [], last: nil) == nil)
        let fixed = planned(at: 2_000).with(fixedWeightKg: 90)
        #expect(SessionPlanner.plannedSets(item: fixed, history: [], last: nil) == nil)
    }
}
