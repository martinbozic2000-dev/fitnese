import Foundation
import Testing
@testable import GymCore

@Suite struct RampProgressionTests {
    private func s(_ kg: Double, _ reps: Int, _ kind: SetKind = .working) -> WorkoutSet {
        WorkoutSet(weightKg: kg, reps: reps, done: true, rir: 1, completedAt: Date(timeIntervalSince1970: 1))
            .with(kind: kind)
    }

    /// 10 inside a range that holds it; the range's own top when it ends below 10 (a 5–8 bench would never reach 10) or
    /// starts at 10 or above.
    @Test func thresholdIsTenOrTheRangesTopWhenTenIsOutsideIt() {
        #expect(RampProgression.threshold(repsMin: 8, reps: 12) == 10)
        #expect(RampProgression.threshold(repsMin: 6, reps: 10) == 10)
        #expect(RampProgression.threshold(repsMin: 5, reps: 8) == 8)
        #expect(RampProgression.threshold(repsMin: nil, reps: 8) == 8)
        #expect(RampProgression.threshold(repsMin: 10, reps: 15) == 15)
        #expect(RampProgression.threshold(repsMin: 12, reps: 20) == 20)
        #expect(RampProgression.threshold(repsMin: nil, reps: 15) == 15)
    }

    @Test func dumbbellsGoUpByTwoEverythingElseByFive() {
        #expect(RampProgression.incrementKg(equipment: "dumbbell") == 2)
        #expect(RampProgression.incrementKg(equipment: "kettlebell") == 2)
        #expect(RampProgression.incrementKg(equipment: "cable") == 5)
        #expect(RampProgression.incrementKg(equipment: "leverage machine") == 5)
        #expect(RampProgression.incrementKg(equipment: "barbell") == 5)
    }

    @Test func anExercisesOwnStepWinsOverTheEquipments() {
        #expect(RampProgression.incrementKg(own: 10, equipment: "leverage machine") == 10)
        #expect(RampProgression.incrementKg(own: 2.5, equipment: "barbell") == 2.5)
        #expect(RampProgression.incrementKg(own: nil, equipment: "leverage machine") == 5)
        #expect(RampProgression.incrementKg(own: 0, equipment: "dumbbell") == 2)
    }

    @Test func tenRepsOnTheTopSetRaisesEverySetByAStep() throws {
        // Lat pulldown, 2026-11-01: 75×10, 85×9, 90×10 → 80 / 90 / 95, two reps fewer each.
        let plan = try #require(RampProgression.next(last: [s(75, 10), s(85, 9), s(90, 10)], threshold: 10,
                                                    incrementKg: 5, repsFloor: 6))
        #expect(plan.progressed)
        #expect(plan.sets.map(\.weightKg) == [80, 90, 95])
        #expect(plan.sets.map(\.reps) == [8, 7, 8])
        #expect(plan.sets.allSatisfy { !$0.done && $0.rir == nil && $0.completedAt == nil })
    }

    @Test func belowTenTheWeightsStayAndTheRepsAreToBeat() throws {
        let plan = try #require(RampProgression.next(last: [s(70, 9), s(75, 8), s(80, 9)], threshold: 10,
                                                    incrementKg: 5, repsFloor: 6))
        #expect(!plan.progressed)
        #expect(plan.sets.map(\.weightKg) == [70, 75, 80])
        #expect(plan.sets.map(\.reps) == [9, 8, 9])
    }

    @Test func theTopSetIsTheHeaviestEvenWithALighterSetAfterIt() throws {
        // Bench: 60, 80, 100×10, then 80×12 — the 100 kg set decides.
        let plan = try #require(RampProgression.next(last: [s(60, 13), s(80, 12), s(100, 10), s(80, 12)],
                                                    threshold: 10, incrementKg: 5, repsFloor: 5))
        #expect(plan.progressed)
        #expect(plan.sets.map(\.weightKg) == [65, 85, 105, 85])
        let held = try #require(RampProgression.next(last: [s(60, 12), s(80, 8), s(100, 7), s(80, 10)],
                                                    threshold: 10, incrementKg: 5, repsFloor: 5))
        #expect(!held.progressed)
    }

    @Test func warmupsStayAndDropSetsComeAlong() throws {
        let plan = try #require(RampProgression.next(last: [s(20, 10, .warmup), s(60, 10), s(40, 12, .drop)],
                                                    threshold: 10, incrementKg: 5, repsFloor: 8))
        #expect(plan.sets.map(\.weightKg) == [20, 65, 45])
        #expect(plan.sets.map(\.kind) == [.warmup, .working, .drop])
        #expect(plan.sets.map(\.reps) == [10, 8, 10])
    }

    @Test func offKeepsTheLastSessionAndNoWorkingSetGivesNothing() throws {
        let kept = try #require(RampProgression.next(last: [s(70, 12)], threshold: 10, incrementKg: 5, repsFloor: 6,
                                                    progress: false))
        #expect(!kept.progressed && kept.sets.map(\.weightKg) == [70])
        #expect(RampProgression.next(last: [s(20, 10, .warmup)], threshold: 10, incrementKg: 5, repsFloor: 6) == nil)
    }

    // MARK: Several sets at the top weight

    /// Leg curl, 2026-12-01: 40×10, 45×10, 45×8. The first set at 45 kg reached 10; the tired one after it doesn't
    /// take the step away.
    @Test func withSeveralSetsAtTheTopWeightTheBestOneDecides() throws {
        let plan = try #require(RampProgression.next(last: [s(40, 10), s(45, 10), s(45, 8)], threshold: 10,
                                                    incrementKg: 5, repsFloor: 8))
        #expect(plan.progressed)
        #expect(plan.sets.map(\.weightKg) == [45, 50, 50])
        #expect(plan.sets.map(\.reps) == [8, 8, 8])
        let held = try #require(RampProgression.next(last: [s(40, 12), s(45, 9), s(45, 8)], threshold: 10,
                                                    incrementKg: 5, repsFloor: 8))
        #expect(!held.progressed)
    }

    /// A set left undone still shows the reps it was planned for: only what was done can earn the step.
    @Test func aSetLeftUndoneDoesNotEarnTheStep() throws {
        let undone = WorkoutSet(weightKg: 45, reps: 10)
        let plan = try #require(RampProgression.next(last: [s(45, 7), undone], threshold: 10, incrementKg: 5,
                                                    repsFloor: 8))
        #expect(!plan.progressed)
        #expect(plan.sets.map(\.weightKg) == [45, 45])
        #expect(RampProgression.topSet(of: [s(45, 7), undone])?.reps == 7)
        #expect(RampProgression.topSet(of: [undone])?.reps == 10, "nothing done: the sets as they are")
    }

    // MARK: A routine's exercise (`nextSets`)

    private func last(_ sets: [WorkoutSet], at seconds: TimeInterval = 1_000) -> (date: Date, entry: WorkoutEntry) {
        (date: Date(timeIntervalSince1970: seconds), entry: WorkoutEntry(exerciseId: "0599", sets: sets))
    }

    private func item(reps: Int = 12, repsMin: Int? = 8, weightKg: Double? = 45, incKg: Double? = nil,
                      setAt: TimeInterval? = nil, mode: ExerciseMode = .reps) -> RoutineExercise {
        RoutineExercise(exerciseId: "0599", sets: 3, reps: reps, repsMin: repsMin, weightKg: weightKg, mode: mode,
                        incKg: incKg, weightSetAt: setAt.map(Date.init(timeIntervalSince1970:)))
    }

    @Test func aRoutinesExerciseStartsFromItsLastSession() {
        let sets = RampProgression.nextSets(item: item(), policy: .double, equipment: "leverage machine",
                                            last: last([s(40, 10), s(45, 10), s(45, 8)]))
        #expect(sets?.map(\.weightKg) == [45, 50, 50])
        let off = RampProgression.nextSets(item: item(), policy: .off, equipment: "leverage machine",
                                           last: last([s(40, 10), s(45, 10), s(45, 8)]))
        #expect(off?.map(\.weightKg) == [40, 45, 45])
        #expect(RampProgression.nextSets(item: item(), policy: .double, equipment: "cable", last: nil) == nil)
        #expect(RampProgression.nextSets(item: item(mode: .time), policy: .double, equipment: "cable",
                                         last: last([s(45, 10)])) == nil)
    }

    /// The plan weight written again after the last session (the same 45 kg) is no new plan: the session still
    /// decides. Another weight is one, so the routine plans the next session.
    @Test func theSameWeightSetAgainKeepsTheLastSessionAnotherWeightWins() {
        let done = last([s(40, 10), s(45, 9), s(45, 8)])
        let same = RampProgression.nextSets(item: item(setAt: 2_000), policy: .double, equipment: "leverage machine",
                                            last: done)
        #expect(same?.map(\.weightKg) == [40, 45, 45])
        #expect(same?.map(\.reps) == [10, 9, 8])
        #expect(RampProgression.nextSets(item: item(weightKg: 50, setAt: 2_000), policy: .double,
                                         equipment: "leverage machine", last: done) == nil)
        #expect(RampProgression.nextSets(item: item(weightKg: nil, setAt: 2_000), policy: .double,
                                         equipment: "leverage machine", last: done) == nil)
        let before = RampProgression.nextSets(item: item(weightKg: 50, setAt: 500), policy: .double,
                                              equipment: "leverage machine", last: done)
        #expect(before?.map(\.weightKg) == [40, 45, 45], "set before the session: the session is newer")
    }

    /// Leg press that only moves in 10 kg steps, and a 5–8 bench that moves at 8 reps.
    @Test func theExercisesOwnStepAndRangeAreUsed() {
        let press = RampProgression.nextSets(item: item(weightKg: 120, incKg: 10), policy: .double,
                                             equipment: "leverage machine", last: last([s(110, 8), s(120, 10)]))
        #expect(press?.map(\.weightKg) == [120, 130])
        let bench = RampProgression.nextSets(item: item(reps: 8, repsMin: 5, weightKg: 100), policy: .double,
                                             equipment: "smith machine",
                                             last: last([s(100, 8), s(80, 9), s(60, 11)]))
        #expect(bench?.map(\.weightKg) == [105, 85, 65])
        #expect(bench?.map(\.reps) == [6, 7, 9])
    }
}
