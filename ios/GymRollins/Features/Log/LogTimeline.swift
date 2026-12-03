import Foundation
import GymCore

/// One row of the Log's history (plan 39): a GymRollins workout or an outside workout from Apple Health.
enum LogItem: Identifiable, Equatable {
    case workout(Workout)
    case outside(HealthActivity)

    var id: UUID {
        switch self {
        case .workout(let workout): workout.id
        case .outside(let activity): activity.id
        }
    }

    var startedAt: Date {
        switch self {
        case .workout(let workout): workout.startedAt
        case .outside(let activity): activity.startedAt
        }
    }
}

/// GymRollins workouts and outside workouts in one history, newest first.
enum LogTimeline {
    /// `workouts` is a page, newest first. While more may follow (`complete` false), an outside workout older than the
    /// page's last workout waits for the next page, so the list doesn't reshuffle when a page loads.
    static func merge(workouts: [Workout], outside: [HealthActivity], complete: Bool) -> [LogItem] {
        let oldest = complete ? nil : workouts.last?.startedAt
        let shown = outside.filter { activity in oldest.map { activity.startedAt >= $0 } ?? true }
        return (workouts.map(LogItem.workout) + shown.map(LogItem.outside)).sorted { a, b in
            a.startedAt != b.startedAt ? a.startedAt > b.startedAt : a.id.uuidString < b.id.uuidString
        }
    }
}

/// One month of the history under its own heading ("December 2026 · 4 treningi").
struct LogMonth: Identifiable, Equatable {
    /// The month's first day.
    let start: Date
    let items: [LogItem]

    var id: Date { start }
    /// GymRollins workouts in the month (outside workouts aren't counted).
    var workoutCount: Int {
        items.reduce(0) { count, item in
            if case .workout = item { return count + 1 }
            return count
        }
    }
}

extension LogTimeline {
    /// `items` (newest first) without the outside workouts unless `includeOutside`.
    static func filter(_ items: [LogItem], includeOutside: Bool) -> [LogItem] {
        guard !includeOutside else { return items }
        return items.filter { if case .workout = $0 { return true } else { return false } }
    }

    /// `items` (newest first) split into months, newest first, each keeping the items' order.
    static func months(_ items: [LogItem], calendar: Calendar) -> [LogMonth] {
        var months: [LogMonth] = []
        var current: (start: Date, items: [LogItem])?
        for item in items {
            let start = calendar.dateInterval(of: .month, for: item.startedAt)?.start ?? item.startedAt
            if let open = current, open.start == start {
                current?.items.append(item)
            } else {
                if let open = current { months.append(LogMonth(start: open.start, items: open.items)) }
                current = (start, [item])
            }
        }
        if let open = current { months.append(LogMonth(start: open.start, items: open.items)) }
        return months
    }
}
