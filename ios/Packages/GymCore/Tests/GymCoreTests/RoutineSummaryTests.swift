import Foundation
import Testing
@testable import GymCore

@Suite struct RoutineSummaryTests {
    private let bench = Exercise(id: "bench", name: "bench press", bodyPart: "chest", equipment: "barbell",
                                 target: "pectorals", secondary: ["triceps", "shoulders"])
    private let pushdown = Exercise(id: "pushdown", name: "pushdown", bodyPart: "upper arms", equipment: "cable",
                                    target: "triceps")
    private let pushup = Exercise(id: "pushup", name: "push-up", bodyPart: "chest", equipment: "body weight",
                                  target: "pectorals")
    private var library: (String) -> Exercise? {
        let all = [bench, pushdown, pushup]
        return { id in all.first { $0.id == id } }
    }

    private func routine(_ items: [RoutineExercise]) -> Routine { Routine(name: "Upper", exercises: items) }

    @Test func durationCountsSetsRestsAndChanges() {
        // 3 × 40 s + 2 × 120 s = 360 s; 3 × 40 s + 2 × 60 s = 240 s; one change 60 s: 660 s = 11 min → 10.
        let r = routine([RoutineExercise(exerciseId: "bench", sets: 3, reps: 8),
                         RoutineExercise(exerciseId: "pushdown", sets: 3, reps: 12)])
        #expect(RoutineSummary.estimatedMinutes(r) { $0.exerciseId == "bench" ? 120 : 60 } == 10)
        #expect(RoutineSummary.estimatedMinutes(routine([])) { _ in 90 } == 0)
        #expect(RoutineSummary.estimatedMinutes(routine([RoutineExercise(exerciseId: "x", sets: 1, reps: 5)])) { _ in 90 }
            == 5)
    }

    @Test func primaryMusclesWinOverSecondary() {
        let r = routine([RoutineExercise(exerciseId: "bench", sets: 3, reps: 8),
                         RoutineExercise(exerciseId: "pushdown", sets: 3, reps: 12),
                         RoutineExercise(exerciseId: "unknown", sets: 3, reps: 12)])
        let muscles = RoutineSummary.muscles(r, exercise: library)
        #expect(muscles.primary == [.chest, .triceps])
        #expect(muscles.secondary == [.shoulders])
    }

    @Test func equipmentOnceInOrderWithoutBodyweight() {
        let r = routine([RoutineExercise(exerciseId: "pushup", sets: 3, reps: 15),
                         RoutineExercise(exerciseId: "bench", sets: 3, reps: 8),
                         RoutineExercise(exerciseId: "pushdown", sets: 3, reps: 12),
                         RoutineExercise(exerciseId: "bench", sets: 2, reps: 5)])
        #expect(RoutineSummary.equipment(r, exercise: library) == ["barbell", "cable"])
    }

    @Test func volumesOfFinishedWorkoutsFromTheRoutineOldestFirst() {
        let id = UUID()
        func workout(_ day: Double, routine: UUID?, ended: Bool = true, kg: Double) -> Workout {
            let start = Date(timeIntervalSince1970: day * 86_400)
            return Workout(startedAt: start, endedAt: ended ? start.addingTimeInterval(3_600) : nil, routineId: routine,
                           name: "W", entries: [WorkoutEntry(exerciseId: "bench",
                                                             sets: [WorkoutSet(weightKg: kg, reps: 10, done: true)])])
        }
        let list = [workout(3, routine: id, kg: 60), workout(1, routine: id, kg: 50), workout(2, routine: nil, kg: 99),
                    workout(4, routine: id, ended: false, kg: 70)]
        let points = RoutineSummary.volumes(list, routineId: id)
        #expect(points.map(\.kg) == [500, 600])
        #expect(RoutineSummary.volumes(list, routineId: id, limit: 1).map(\.kg) == [600])
    }
}
