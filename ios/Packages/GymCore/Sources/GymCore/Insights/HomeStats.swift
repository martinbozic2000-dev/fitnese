import Foundation

/// The home screen's week and streak (Motra): no weekly target, so a week counts when it has any workout.
public enum HomeStats {
    /// Consecutive weeks (Monday to Sunday in `calendar`) with at least one workout, ending with this week when it
    /// has one, else with last week (this week isn't over yet). 0 when last week had none either.
    public static func weekStreak(_ starts: [Date], now: Date, calendar: Calendar) -> Int {
        let weeks = Set(starts.compactMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start })
        guard var week = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        if !weeks.contains(week) {
            guard let last = calendar.date(byAdding: .weekOfYear, value: -1, to: week) else { return 0 }
            week = last
        }
        var streak = 0
        while weeks.contains(week) {
            streak += 1
            guard let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: week) else { break }
            week = previous
        }
        return streak
    }

    /// This week's days (Monday first) with their date and whether a workout started on it.
    public static func week(_ starts: [Date], now: Date, calendar: Calendar) -> [(date: Date, trained: Bool)] {
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: now) else { return [] }
        let trainedDays = Set(starts.map { calendar.startOfDay(for: $0) })
        return (0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: interval.start).map { day in
                (date: day, trained: trainedDays.contains(calendar.startOfDay(for: day)))
            }
        }
    }

    /// How ready a routine's muscles are (Motra's "match"): the mean recovery of the groups its exercises work as
    /// primary, 0…100; nil when none is known.
    public static func readiness(_ routine: Routine, exercise: (String) -> Exercise?,
                                 recovery: (MuscleGroup) -> Int) -> Int? {
        let groups = RoutineSummary.muscles(routine, exercise: exercise).primary
        guard !groups.isEmpty else { return nil }
        let total = groups.reduce(0) { $0 + recovery($1) }
        return Int((Double(total) / Double(groups.count)).rounded())
    }
}
