import Foundation
import GymCore
import Testing
@testable import GymRollins

/// Plan 39: the Log's history puts outside workouts between GymRollins workouts by start, newest first.
@Suite struct LogTimelineTests {
    private let now = ISO8601DateFormatter().date(from: "2026-09-26T09:00:00Z")!

    private func workout(daysAgo: Double) -> Workout {
        let start = now.addingTimeInterval(-daysAgo * 86_400)
        return Workout(startedAt: start, endedAt: start.addingTimeInterval(3_600), name: "Push")
    }

    private func walk(daysAgo: Double) -> HealthActivity {
        let start = now.addingTimeInterval(-daysAgo * 86_400)
        return HealthActivity(id: UUID(), kind: "walking", startedAt: start, endedAt: start.addingTimeInterval(1_800),
                              durationS: 1_800, sourceName: "Apple Watch", fromWatch: true)
    }

    @Test func outsideWorkoutsSitBetweenWorkoutsNewestFirst() {
        let w1 = workout(daysAgo: 1), w3 = workout(daysAgo: 3)
        let recent = walk(daysAgo: 0.5), between = walk(daysAgo: 2)
        let items = LogTimeline.merge(workouts: [w1, w3], outside: [recent, between], complete: true)
        #expect(items.map(\.id) == [recent.id, w1.id, between.id, w3.id])
    }

    @Test func olderOutsideWorkoutsWaitForTheNextPage() {
        let w1 = workout(daysAgo: 1), w3 = workout(daysAgo: 3)
        let between = walk(daysAgo: 2), older = walk(daysAgo: 5)
        let page = LogTimeline.merge(workouts: [w1, w3], outside: [between, older], complete: false)
        #expect(page.map(\.id) == [w1.id, between.id, w3.id])
        let all = LogTimeline.merge(workouts: [w1, w3], outside: [between, older], complete: true)
        #expect(all.last?.id == older.id)
    }

    @Test func withoutWorkoutsEveryOutsideWorkoutShows() {
        let a = walk(daysAgo: 1), b = walk(daysAgo: 4)
        #expect(LogTimeline.merge(workouts: [], outside: [a, b], complete: true).map(\.id) == [a.id, b.id])
    }

    // MARK: Months and filter (Dnevnik)

    @Test func historySplitsIntoMonthsNewestFirst() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let sep = workout(daysAgo: 1), sepWalk = walk(daysAgo: 2)
        let aug = workout(daysAgo: 30), aug2 = workout(daysAgo: 40)
        let items = LogTimeline.merge(workouts: [sep, aug, aug2], outside: [sepWalk], complete: true)
        let months = LogTimeline.months(items, calendar: utc)
        #expect(months.count == 2)
        #expect(months[0].items.map(\.id) == [sep.id, sepWalk.id])
        #expect(months[0].workoutCount == 1) // the walk isn't a workout
        #expect(months[1].items.map(\.id) == [aug.id, aug2.id])
        #expect(months[1].start == ISO8601DateFormatter().date(from: "2026-08-01T00:00:00Z"))
        #expect(LogTimeline.months([], calendar: utc).isEmpty)
    }

    @Test func treningiHidesOutsideWorkoutsAndVseKeepsThem() {
        let w = workout(daysAgo: 1), a = walk(daysAgo: 2)
        let items = LogTimeline.merge(workouts: [w], outside: [a], complete: true)
        #expect(LogTimeline.filter(items, includeOutside: false).map(\.id) == [w.id])
        #expect(LogTimeline.filter(items, includeOutside: true).map(\.id) == [w.id, a.id])
    }
}

