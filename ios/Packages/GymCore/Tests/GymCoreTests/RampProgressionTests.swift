import Foundation
import Testing
@testable import GymCore

@Suite struct RampProgressionTests {
    private func s(_ kg: Double, _ reps: Int, _ kind: SetKind = .working) -> WorkoutSet {
        WorkoutSet(weightKg: kg, reps: reps, done: true, rir: 1, completedAt: Date(timeIntervalSince1970: 1))
            .with(kind: kind)
    }

    @Test func thresholdIsTenUnlessTheRangeStartsAboveIt() {
        #expect(RampProgression.threshold(repsMin: 8, reps: 12) == 10)
        #expect(RampProgression.threshold(repsMin: 5, reps: 8) == 10)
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
}
