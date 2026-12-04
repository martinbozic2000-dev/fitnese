import Foundation
import Testing
@testable import GymCore

@Suite struct ActualRestTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// A done set of `reps` logged `at` seconds after `t0`.
    private func done(_ reps: Int, at seconds: TimeInterval, kind: SetKind = .working) -> WorkoutSet {
        WorkoutSet(weightKg: 60, reps: reps, done: true, completedAt: t0.addingTimeInterval(seconds)).with(kind: kind)
    }

    private func undone(_ reps: Int) -> WorkoutSet { WorkoutSet(weightKg: 60, reps: reps) }

    @Test func theGapBetweenTwoChecksLessTheSetsLength() {
        // 10 reps × 3 s = 30 s of set: 2:07 between the ✓ is a 1:37 rest.
        let sets = [done(10, at: 0), done(10, at: 127)]
        #expect(ActualRest.before(sets, at: 1, mode: .reps) == 97)
    }

    @Test func theFirstSetAndSetsWithoutARestHaveNone() {
        let sets = [done(8, at: 0, kind: .warmup), done(10, at: 100), done(6, at: 110, kind: .drop)]
        #expect(ActualRest.before(sets, at: 0, mode: .reps) == nil, "nothing before the first set")
        #expect(ActualRest.before(sets, at: 2, mode: .reps) == nil, "a drop set follows straight away")
        #expect(ActualRest.before(sets, at: 1, mode: .reps) == 70, "the rest after the warm-up is measured too")
    }

    @Test func anUndoneOrUntimedSetHasNone() {
        #expect(ActualRest.before([done(10, at: 0), undone(10)], at: 1, mode: .reps) == nil)
        let noTime = WorkoutSet(weightKg: 60, reps: 10, done: true)
        #expect(ActualRest.before([noTime, done(10, at: 120)], at: 1, mode: .reps) == nil)
        #expect(ActualRest.before([done(10, at: 0)], at: 5, mode: .reps) == nil, "out of range")
    }

    @Test func setsLoggedTogetherOrAForgottenCheckAreNoRest() {
        #expect(ActualRest.before([done(10, at: 0), done(10, at: 0)], at: 1, mode: .reps) == nil, "Log All Sets")
        #expect(ActualRest.before([done(10, at: 0), done(10, at: 34)], at: 1, mode: .reps) == nil, "4 s left")
        #expect(ActualRest.before([done(10, at: 0), done(10, at: 35)], at: 1, mode: .reps) == 5)
        #expect(ActualRest.before([done(10, at: 0), done(10, at: 930)], at: 1, mode: .reps) == 900)
        #expect(ActualRest.before([done(10, at: 0), done(10, at: 931)], at: 1, mode: .reps) == nil, "past 15 min")
    }

    @Test func timedAndCardioSetsTakeOffTheirOwnLength() {
        let plank = WorkoutSet(weightKg: 0, reps: 0, sec: 60, done: true, completedAt: t0.addingTimeInterval(150))
        #expect(ActualRest.before([done(0, at: 0), plank], at: 1, mode: .time) == 90)
        let run = WorkoutSet(weightKg: 0, reps: 0, minutes: 2, done: true, completedAt: t0.addingTimeInterval(200))
        #expect(ActualRest.before([done(0, at: 0), run], at: 1, mode: .cardio) == 80)
    }

    @Test func workingRestsSkipTheRestAfterWarmupsAndSupersets() {
        let sets = [done(10, at: 0, kind: .warmup), done(10, at: 60), done(10, at: 160), done(10, at: 280)]
        let entry = WorkoutEntry(exerciseId: "bench", sets: sets)
        #expect(ActualRest.workingRests(of: entry, mode: .reps) == [70, 90])
        let superset = WorkoutEntry(exerciseId: "bench", sets: sets, supersetGroup: "A")
        #expect(ActualRest.workingRests(of: superset, mode: .reps).isEmpty)
    }

    /// An entry of working sets of 10 reps whose rests are `rests` seconds.
    private func entry(rests: [TimeInterval]) -> WorkoutEntry {
        var at: TimeInterval = 0
        var sets = [done(10, at: 0)]
        for rest in rests {
            at += rest + 30
            sets.append(done(10, at: at))
        }
        return WorkoutEntry(exerciseId: "row", sets: sets)
    }

    @Test func usualIsTheMedianRoundedToFiveSeconds() {
        let entries = [entry(rests: [97, 101]), entry(rests: [92, 140]), entry(rests: [88])]
        // 88, 92, 97, 101, 140 → 97 → 95.
        #expect(ActualRest.usual(entries: entries, mode: .reps) == 95)
        // An even count takes the middle two: 92, 97, 101, 140 → 99 → 100.
        #expect(ActualRest.usual(entries: [entry(rests: [97, 101]), entry(rests: [92, 140])], mode: .reps) == 100)
    }

    @Test func usualNeedsEnoughRestsAndOnlyTheLatestWorkouts() {
        #expect(ActualRest.usual(entries: [entry(rests: [90, 90, 90])], mode: .reps) == nil, "3 rests aren't enough")
        let latest = Array(repeating: entry(rests: [60]), count: 5)
        let older = Array(repeating: entry(rests: [300, 300, 300]), count: 3)
        #expect(ActualRest.usual(entries: latest + older, mode: .reps) == 60, "only the 5 latest workouts count")
    }

    @Test func usualIsAtLeastThirtySeconds() {
        #expect(ActualRest.usual(entries: [entry(rests: [10, 12, 14, 16])], mode: .reps) == 30)
    }

    @Test func theUsualRestComesBeforeTheTypeSuggestionButNotTheOwnersOwn() {
        let fly = Exercise(id: "fly", name: "cable fly", bodyPart: "chest", equipment: "cable", target: "pectorals",
                           secondary: [], mode: .reps)
        #expect(ExerciseRest.suggested(for: fly, defaultSec: 120, usual: 105) == 105)
        #expect(ExerciseRest.suggested(for: fly, defaultSec: 120, usual: nil) == 90)
        #expect(ExerciseRest.working(custom: nil, exercise: fly, defaultSec: 120, usual: 105) == 105)
        #expect(ExerciseRest.working(custom: 150, exercise: fly, defaultSec: 120, usual: 105) == 150)
        #expect(ExerciseRest.custom(choosing: 105, exercise: fly, defaultSec: 120, usual: 105) == nil,
                "picking the usual rest keeps following it")
        #expect(ExerciseRest.custom(choosing: 90, exercise: fly, defaultSec: 120, usual: 105) == 90)
    }
}
