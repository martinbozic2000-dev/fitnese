import Foundation
import Testing
@testable import GymCore

struct HardSetsTests {
    @Test func warmupsUndoneAndEmptySetsDontCount() {
        #expect(HardSets.isHard(WorkoutSet(weightKg: 60, reps: 8, done: true)))
        #expect(!HardSets.isHard(WorkoutSet(weightKg: 60, reps: 8, done: true, warmup: true)))
        #expect(!HardSets.isHard(WorkoutSet(weightKg: 60, reps: 8, done: false)))
        #expect(!HardSets.isHard(WorkoutSet(weightKg: 60, reps: 0, done: true)))
    }

    @Test func bodyweightAndTimedSetsCount() {
        #expect(HardSets.isHard(WorkoutSet(weightKg: 0, reps: 12, done: true)))
        #expect(HardSets.isHard(WorkoutSet(weightKg: 0, reps: 1, sec: 45, done: true)))
        #expect(HardSets.isHard(WorkoutSet(weightKg: 0, reps: 0, sec: 45, done: true)))
        #expect(HardSets.isHard(WorkoutSet(weightKg: 0, reps: 0, minutes: 2, done: true)))
    }

    @Test func effortFromRirOrRpe() {
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1)) == 1.15) // not rated: taken to failure
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 0)) == 1.15) // failure costs more
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 0.5)) == 1.15)
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 1)) == 1)
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 2)) == 0.9)
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 3)) == 0.75)
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 4)) == 0.6)
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 5)) == 0.5)
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 6)) == 0.35)
        #expect(HardSets.effort(rir: 9) == 0.2)
        #expect(HardSets.effort(rir: 24) == 0.1)
        #expect(HardSets.effort(rir: -1) == 1.15)
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rpe: 8)) == 0.9) // RIR 2
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rpe: 10)) == 1.15)
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 2, rpe: 10)) == 0.9) // RIR wins
        #expect(HardSets.effort(WorkoutSet(weightKg: 1, reps: 1, rir: 2.5)) == 0.9) // rounds down to the harder band
    }

    @Test func effortFromTheShareOfThePossibleRepsDone() {
        #expect(HardSets.effort(share: 1) == 1)
        #expect(HardSets.effort(share: 0.9) == 1)
        #expect(HardSets.effort(share: 0.8) == 0.9)
        #expect(HardSets.effort(share: 0.7) == 0.75)
        #expect(HardSets.effort(share: 0.6) == 0.6)
        #expect(HardSets.effort(share: 0.5) == 0.5)
        #expect(HardSets.effort(share: 0.4) == 0.35)
        #expect(HardSets.effort(share: 0.3) == 0.2)
        #expect(HardSets.effort(share: 0.1) == 0.1)
    }

    @Test func setsWithoutRirAreJudgedAgainstTheExercisesStrengthThatDay() {
        // Ramp to a logged top set: 100×8 at RIR 1 → 1RM 130 → 80 kg allows ~19 reps (9 of them: about half),
        // 60 kg ~35 (11 of them: under a third).
        let ramp = [WorkoutSet(weightKg: 60, reps: 11, done: true), WorkoutSet(weightKg: 80, reps: 9, done: true),
                    WorkoutSet(weightKg: 100, reps: 8, done: true, rir: 1)]
        #expect(HardSets.efforts(ramp) == [0.2, 0.5, 1])
        // Nothing logged (owner, 2026-12-03: nearly every set goes to failure): the top weight is taken to failure;
        // 60×10 is within 90 % of it: a working set a rep short at most; 55×10 did over half its possible reps.
        let rows = [WorkoutSet(weightKg: 55, reps: 10, done: true), WorkoutSet(weightKg: 60, reps: 10, done: true),
                    WorkoutSet(weightKg: 65, reps: 10, done: true)]
        #expect(HardSets.efforts(rows) == [0.6, 1, 1.15])
        // One weight, fewer reps as the sets go on (25×16, 12, 10): every set to failure.
        let straight = [WorkoutSet(weightKg: 25, reps: 16, done: true), WorkoutSet(weightKg: 25, reps: 12, done: true),
                        WorkoutSet(weightKg: 25, reps: 10, done: true)]
        #expect(HardSets.efforts(straight) == [1.15, 1.15, 1.15])
        // With a RIR logged for the exercise, its other sets at that weight are judged against it, not taken to
        // failure: the same 60×8 as a set rated RIR 3 is RIR 3 too.
        let rated = [WorkoutSet(weightKg: 60, reps: 8, done: true, rir: 3), WorkoutSet(weightKg: 60, reps: 8, done: true)]
        #expect(HardSets.efforts(rated) == [0.75, 0.75])
        // A drop set without RIR goes to failure; bodyweight and timed sets count fully.
        let drop = [WorkoutSet(weightKg: 100, reps: 8, done: true, rir: 1),
                    WorkoutSet(weightKg: 60, reps: 10, done: true, style: .drop)]
        #expect(HardSets.efforts(drop) == [1, 1.15])
        #expect(HardSets.efforts([WorkoutSet(weightKg: 0, reps: 12, done: true)]) == [1.15])
        #expect(HardSets.efforts([WorkoutSet(weightKg: 0, reps: 0, sec: 45, done: true)]) == [1.15])
        // A logged RIR is used as it is.
        #expect(HardSets.efforts([WorkoutSet(weightKg: 60, reps: 8, done: true, rir: 3)]) == [0.75])
    }

    @Test func loadsPerGroupForOneWorkout() {
        let w = InsightsFixture.workout("2026-09-25T18:00:00Z", [
            ("0025", InsightsFixture.sets(1, warmup: true) + InsightsFixture.sets(3, rir: 1)),
            ("0025", InsightsFixture.sets(1, rir: 3)),
        ])
        let loads = MuscleLoads.of(w, exercise: InsightsFixture.lookup)
        #expect(loads[.chest] == MuscleLoads.Load(sets: 4, load: 3.75))
        #expect(loads[.triceps] == MuscleLoads.Load(sets: 2, load: 1.875))
        #expect(loads[.shoulders] == MuscleLoads.Load(sets: 2, load: 1.875))
        #expect(loads[.biceps] == nil)
    }

    @Test func unknownExerciseAndCardioAreSkipped() {
        let w = InsightsFixture.workout("2026-09-25T18:00:00Z", [
            ("nope", InsightsFixture.sets(3)), ("run", InsightsFixture.sets(1, reps: 1, sec: 1_800)),
        ])
        #expect(MuscleLoads.of(w, exercise: InsightsFixture.lookup).isEmpty)
    }
}
