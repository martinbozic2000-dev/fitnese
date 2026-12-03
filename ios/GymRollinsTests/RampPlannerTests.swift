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
}
