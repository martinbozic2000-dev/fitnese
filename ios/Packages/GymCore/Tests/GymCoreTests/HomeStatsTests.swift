import Foundation
import Testing
@testable import GymCore

@Suite struct HomeStatsTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Europe/Ljubljana")!
        return c
    }

    private func day(_ s: String, _ hour: Int = 18) -> Date {
        var parts = DateComponents()
        let p = s.split(separator: "-").map { Int($0)! }
        parts.year = p[0]; parts.month = p[1]; parts.day = p[2]; parts.hour = hour
        return calendar.date(from: parts)!
    }

    @Test func streakCountsWeeksWithAnyWorkoutWithoutATarget() {
        // Weeks of 2026-11-16, 11-23, 11-30 each have one workout; now is Thursday 12-03.
        let starts = [day("2026-11-17"), day("2026-11-25"), day("2026-12-01")]
        #expect(HomeStats.weekStreak(starts, now: day("2026-12-03"), calendar: calendar) == 3)
    }

    @Test func thisWeekWithoutAWorkoutYetKeepsLastWeeksStreak() {
        let starts = [day("2026-11-17"), day("2026-11-25")]
        #expect(HomeStats.weekStreak(starts, now: day("2026-12-03"), calendar: calendar) == 2)
        #expect(HomeStats.weekStreak([day("2026-11-10")], now: day("2026-12-03"), calendar: calendar) == 0)
        #expect(HomeStats.weekStreak([], now: day("2026-12-03"), calendar: calendar) == 0)
    }

    @Test func weekRunsMondayToSundayWithTrainedDays() {
        let week = HomeStats.week([day("2026-12-01", 9), day("2026-12-02", 23)], now: day("2026-12-03"),
                                  calendar: calendar)
        #expect(week.count == 7)
        #expect(calendar.component(.day, from: week[0].date) == 30)
        #expect(week.map(\.trained) == [false, true, true, false, false, false, false])
    }

    @Test func readinessIsTheMeanRecoveryOfThePrimaryMuscles() {
        let bench = Exercise(id: "bench", name: "bench press", bodyPart: "chest", equipment: "barbell",
                             target: "pectorals", secondary: ["triceps"])
        let curl = Exercise(id: "curl", name: "curl", bodyPart: "upper arms", equipment: "cable", target: "biceps")
        let routine = Routine(name: "Upper", exercises: [RoutineExercise(exerciseId: "bench", sets: 3, reps: 8),
                                                         RoutineExercise(exerciseId: "curl", sets: 3, reps: 12)])
        let library = { (id: String) in [bench, curl].first { $0.id == id } }
        let percent: (MuscleGroup) -> Int = { $0 == .chest ? 80 : ($0 == .biceps ? 100 : 0) }
        #expect(HomeStats.readiness(routine, exercise: library, recovery: percent) == 90)
        #expect(HomeStats.readiness(Routine(name: "Empty"), exercise: library, recovery: percent) == nil)
    }
}
