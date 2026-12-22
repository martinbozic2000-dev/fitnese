import Foundation
import GymCore
import GymData
import GymWatchLink
import Testing
@testable import GymRollins

/// What the phone sends the watch for the in-progress workout (plan 17).
@MainActor
@Suite struct WatchStateMapperTests {
    typealias Fixture = WatchSessionActionTests
    let clock = Fixture.Clock()
    let profile = Profile(unit: .lb)

    private func map(_ session: WorkoutSession?, profile: Profile? = nil, claimed: Bool = false) -> WatchWorkout? {
        WatchStateMapper.workout(session: session, now: clock.now, profile: profile ?? self.profile,
                                 exercise: Fixture.lookup, watchRecordsHealth: { _ in claimed })
    }

    @Test func mapsTheNextPlannedSetInTheUsersUnit() throws {
        let lb135 = UnitConverter.toKg(135, from: .lb)
        let s = Fixture.makeSession(clock, entries: [
            WorkoutEntry(exerciseId: "0025", sets: (0..<5).map { _ in WorkoutSet(weightKg: lb135, reps: 8) })
        ])
        s.logNextSet(entryId: s.workout.entries[0].id, weightKg: lb135, reps: 8)
        s.logNextSet(entryId: s.workout.entries[0].id, weightKg: lb135, reps: 8)
        let w = try #require(map(s, claimed: true))
        let next = try #require(w.next)
        #expect(w.id == s.workout.id)
        #expect(w.name == "Push")
        #expect(next.exerciseName == "Barbell Bench Press")
        #expect(next.setLabel == "Set 3/5")
        #expect(next.setDetail == "135 lb × 8")
        #expect(next.setId == s.workout.entries[0].sets[2].id)
        #expect(abs(next.weight - 135) < 0.001)
        #expect(next.reps == 8)
        #expect(next.canLog)
        #expect(w.rest == WatchRest(startedAt: clock.now, endsAt: clock.now.addingTimeInterval(120)))
        #expect(w.watchRecordsHealth)
        #expect(!w.hasPrevious && !w.hasNext)
    }

    @Test func aRestThatRanOutIsStillSentSoTheWatchCountsTheOvertime() throws {
        let s = Fixture.makeSession(clock)
        s.logNextSet(entryId: s.workout.entries[0].id, weightKg: 60, reps: 8)
        let rest = WatchRest(startedAt: clock.now, endsAt: clock.now.addingTimeInterval(120))
        clock.now = clock.now.addingTimeInterval(200)
        #expect(try #require(map(s)).rest == rest, "80 s past its end: still the same rest")
        s.skipRest()
        #expect(try #require(map(s)).rest == nil, "Skip ends it")
    }

    @Test func theCrownGridIsThePhonesLoadIncrement() throws {
        let s = Fixture.makeSession(clock)
        let bench = try #require(map(s)?.next)
        let barbell = profile.barbellRounder
        #expect(bench.grid == WatchLoadGrid(unit: .lb, step: barbell.step, offset: barbell.offset))
        s.select(s.workout.entries[2].id)
        let curl = try #require(map(s)?.next)
        #expect(curl.grid == WatchLoadGrid(unit: .lb, step: profile.dumbbellRounder.step, offset: 0))
        let kg = try #require(map(s, profile: Profile(unit: .kg))?.next)
        #expect(kg.grid.unit == .kg)
        #expect(kg.weight == 12)
    }

    @Test func exerciseNavigationFlags() throws {
        let s = Fixture.makeSession(clock)
        let first = try #require(map(s))
        #expect(!first.hasPrevious && first.hasNext)
        s.select(s.workout.entries[1].id)
        let middle = try #require(map(s))
        #expect(middle.hasPrevious && middle.hasNext)
        #expect(middle.next?.canLog == false) // plank: logged on the phone
        #expect(middle.next?.setDetail == "45 s")
    }

    /// The watch gets how each exercise of the workout moves, by its entry, for those something is known of.
    @Test func theKnownExercisesMotionGoesAlong() throws {
        let s = Fixture.makeSession(clock)
        #expect(try #require(map(s)).motions == nil)
        let entry = s.workout.entries[1]
        let signature = MotionSignature(values: [1, 2, 3])
        let w = try #require(WatchStateMapper.workout(
            session: s, now: clock.now, profile: profile, exercise: Fixture.lookup, watchRecordsHealth: { _ in false },
            motions: { $0 == entry.exerciseId ? [signature] : [] }))
        #expect(w.motions == [WatchExerciseMotion(id: entry.id, signatures: [signature])])
    }

    /// What a saved workout teaches from: its done sets only, and nothing while it is still running.
    @Test func onlyAFinishedWorkoutsDoneSetsTeach() throws {
        let s = Fixture.makeSession(clock)
        clock.now = clock.now.addingTimeInterval(60)
        s.logNextSet(entryId: s.workout.entries[0].id, weightKg: 60, reps: 7)
        #expect(MotionSignatureStore.learnable(s.workout) == nil)
        let end = clock.now.addingTimeInterval(60)
        let saved = Workout(id: s.workout.id, startedAt: s.workout.startedAt, endedAt: end, name: "Push",
                            entries: s.workout.entries)
        let learnable = try #require(MotionSignatureStore.learnable(saved))
        #expect(learnable.id == saved.id && learnable.start == saved.startedAt && learnable.end == end)
        #expect(learnable.sets == [.init(exerciseId: s.workout.entries[0].exerciseId, reps: 7, completedAt: clock.now)])
    }

    @Test func pausedClockAndDoneWorkout() throws {
        let s = Fixture.makeSession(clock)
        clock.now = clock.now.addingTimeInterval(60)
        s.togglePause()
        let paused = try #require(map(s))
        #expect(paused.pausedAt == clock.now)
        #expect(paused.startedAt == s.workout.startedAt)
        s.markAllDone()
        let done = try #require(map(s))
        #expect(done.next == nil)
        #expect(done.status == "All sets done")
    }

    @Test func nothingWithoutARunningWorkout() throws {
        #expect(map(nil) == nil)
        let s = Fixture.makeSession(clock)
        _ = try s.finish(discardingUndone: true)
        #expect(map(s) == nil)
    }

    @Test func loggedWeightKeepsThePlannedKilogramsWhenUnchanged() {
        let planned = PoundWeight(kg: 61.2, lb: nil) // 134.9 lb: the watch shows (and sends back) a rounded value
        let shown = UnitConverter.fromKg(61.2, to: .lb)
        #expect(WatchStateMapper.loggedWeight(weight: shown, unit: .lb, planned: planned) == planned)
        #expect(abs(WatchStateMapper.loggedWeight(weight: 145, unit: .lb, planned: planned).kg
            - UnitConverter.toKg(145, from: .lb)) < 1e-9)
        #expect(WatchStateMapper.loggedWeight(weight: 62.5, unit: .kg, planned: planned).kg == 62.5)
    }
}
