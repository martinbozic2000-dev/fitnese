import Testing
@testable import GymCore

@Suite struct EffortTargetTests {
    private func ex(_ name: String, _ equipment: String) -> Exercise {
        Exercise(id: name, name: name, bodyPart: "chest", equipment: equipment, target: "pectorals")
    }

    private let set = WorkoutSet(weightKg: 100, reps: 8)

    @Test func workingSetsGoToFailure() {
        #expect(EffortTarget.of(set, exercise: ex("smith bench press", "smith machine"), mode: .reps) == .failure)
        #expect(EffortTarget.of(set, exercise: ex("cable low fly", "cable"), mode: .reps) == .failure)
        #expect(EffortTarget.of(set, exercise: nil, mode: .reps) == .failure)
    }

    @Test func barbellHingesAndSquatsKeepReserve() {
        #expect(EffortTarget.of(set, exercise: ex("barbell romanian deadlift", "barbell"), mode: .reps) == .reserve)
        #expect(EffortTarget.of(set, exercise: ex("barbell full squat", "barbell"), mode: .reps) == .reserve)
        // Machines of the same pattern are safe to take to failure.
        #expect(EffortTarget.of(set, exercise: ex("sled hack squat", "sled machine"), mode: .reps) == .failure)
    }

    @Test func warmupsAndCooldownsHaveNoTarget_dropSetsFail() {
        let bench = ex("smith bench press", "smith machine")
        #expect(EffortTarget.of(set.with(kind: .warmup), exercise: bench, mode: .reps) == nil)
        #expect(EffortTarget.of(set.with(kind: .cooldown), exercise: bench, mode: .reps) == nil)
        #expect(EffortTarget.of(set.with(kind: .drop), exercise: bench, mode: .reps) == .failure)
    }

    @Test func timedAndCardioHaveNoTarget() {
        #expect(EffortTarget.of(set, exercise: nil, mode: .time) == nil)
        #expect(EffortTarget.of(set, exercise: nil, mode: .cardio) == nil)
    }
}
