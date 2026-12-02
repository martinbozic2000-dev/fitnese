import Foundation
import GymCore
import Testing
@testable import GymRollins

/// The minimized workout on the home screen: the exercise and its next set.
@Suite struct MiniWorkoutTextTests {
    private let bench = WorkoutEntry(exerciseId: "bench", sets: [
        WorkoutSet(weightKg: 15, reps: 8, done: true), WorkoutSet(weightKg: 15, reps: 8),
    ])
    private let row = WorkoutEntry(exerciseId: "row", sets: [WorkoutSet(weightKg: 0, reps: 12)])

    private func line(current: UUID?, entries: [WorkoutEntry]) -> String {
        let workout = Workout(startedAt: Date(timeIntervalSince1970: 0), name: "Upper", entries: entries)
        return MiniWorkoutText.line(workout: workout, currentEntryId: current, exercise: { _ in nil }, unit: .kg)
    }

    @Test func showsTheCurrentExerciseAndItsNextSet() {
        let text = line(current: bench.id, entries: [bench, row])
        #expect(text.hasPrefix("Bench \u{00B7} Naslednja: 8 \u{00D7} 15"))
    }

    @Test func withoutACurrentEntryTheFirstOneWithSetsLeft() {
        let done = WorkoutEntry(exerciseId: "bench", sets: [WorkoutSet(weightKg: 15, reps: 8, done: true)])
        #expect(line(current: nil, entries: [done, row]).hasSuffix("Naslednja: 12 pon."))
        #expect(line(current: done.id, entries: [done]) == "Bench")
        #expect(line(current: nil, entries: []) == "Trening")
    }
}
