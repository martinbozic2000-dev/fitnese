import Foundation
import GymCore
import GymWatchLink
import Testing
@testable import GymRollins

/// The phone applies watch commands once, through `WorkoutSession.perform`, and only while they still apply.
@MainActor
@Suite struct WatchCommandHandlerTests {
    typealias Fixture = WatchSessionActionTests

    final class Recorder {
        var session: WorkoutSession?
        var healthEnabled = true
        var starts = 0
        var claims: [UUID] = []
        var recorded: [UUID] = []
        var heartRates: [Int] = []
        var counts: [(setId: UUID, entry: RepCountEntry)] = []
    }

    let clock = Fixture.Clock()
    let recorder = Recorder()
    let suite = "watch-handler-\(UUID())"

    private func makeHandler() -> WatchCommandHandler {
        let defaults = UserDefaults(suiteName: suite)!
        let recorder = self.recorder
        return WatchCommandHandler(defaults: defaults, hooks: WatchCommandHandler.Hooks(
            session: { recorder.session },
            exercise: Fixture.lookup,
            healthEnabled: { recorder.healthEnabled },
            startToday: {
                recorder.starts += 1
                return true
            },
            acceptClaim: { recorder.claims.append($0) },
            recorded: { recorder.recorded.append($0) },
            heartRate: { _, bpm in recorder.heartRates.append(bpm) },
            repCount: { setId, entry in recorder.counts.append((setId: setId, entry: entry)) }))
    }

    private func command(_ action: WatchAction) -> WatchCommand {
        WatchCommand(issuedAt: clock.now, action: action)
    }

    private func logBench(_ s: WorkoutSession, weight: Double, unit: WatchWeightUnit = .lb, reps: Int = 8) -> WatchCommand {
        let entry = s.workout.entries[0]
        let set = entry.sets.first { !$0.done }!
        return command(.logSet(workoutId: s.workout.id, entryId: entry.id, setId: set.id, weight: weight, unit: unit,
                               reps: reps))
    }

    @Test func theHeartRateReachesTheRunningWorkoutOnlyAndIsNeverLedgered() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let handler = makeHandler()
        let reading = command(.heartRate(workoutId: s.workout.id, bpm: 128))
        #expect(handler.handle(reading) == .applied)
        #expect(handler.handle(reading) == .applied, "not remembered: the ledger isn't rewritten every few seconds")
        #expect(handler.handle(command(.heartRate(workoutId: UUID(), bpm: 130))) == .ignored, "another workout")
        #expect(handler.handle(command(.heartRate(workoutId: s.workout.id, bpm: 400))) == .ignored, "not a heart rate")
        #expect(recorder.heartRates == [128, 128])
    }

    @Test func whatTheWatchCountedIsKeptForASetOfTheRunningWorkoutAndLogsNothing() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let handler = makeHandler()
        let set = s.workout.entries[0].sets[0]
        let told = command(.repCount(workoutId: s.workout.id, setId: set.id, counted: 7, planned: 8, onWatch: true))
        #expect(handler.handle(told) == .applied)
        #expect(recorder.counts.count == 1)
        #expect(recorder.counts.first?.setId == set.id)
        #expect(recorder.counts.first?.entry == RepCountEntry(counted: 7, planned: 8, onWatch: true, at: clock.now))
        #expect(handler.handle(told) == .duplicate)
        // Nothing counted is told too (the set was logged as planned, or on the phone).
        let nothing = command(.repCount(workoutId: s.workout.id, setId: set.id, counted: nil, planned: 8,
                                        onWatch: false))
        #expect(handler.handle(nothing) == .applied)
        #expect(recorder.counts.count == 2)
        #expect(recorder.counts.last?.entry.counted == nil)
        #expect(recorder.counts.last?.entry.onWatch == false)
        // Another workout, a set that isn't this workout's, a count that is no rep count: not kept.
        #expect(handler.handle(command(.repCount(workoutId: UUID(), setId: set.id, counted: 7, planned: 8,
                                                 onWatch: true))) == .ignored)
        #expect(handler.handle(command(.repCount(workoutId: s.workout.id, setId: UUID(), counted: 7, planned: 8,
                                                 onWatch: true))) == .ignored)
        #expect(handler.handle(command(.repCount(workoutId: s.workout.id, setId: set.id, counted: 5_000, planned: 8,
                                                 onWatch: true))) == .ignored)
        #expect(recorder.counts.count == 2)
        // The set itself is logged by its own command only.
        #expect(!s.workout.entries[0].sets[0].done)
    }

    @Test func aLiveHeartRateIsShownWhileFreshAndForItsWorkoutOnly() {
        let id = UUID()
        let at = Date(timeIntervalSince1970: 1_000)
        let reading = LiveHeartRate(workoutId: id, bpm: 131, at: at)
        #expect(reading.shown(for: id, at: at.addingTimeInterval(20)) == 131)
        #expect(reading.shown(for: id, at: at.addingTimeInterval(21)) == nil)
        #expect(reading.shown(for: UUID(), at: at) == nil)
    }

    @Test func logSetConvertsTheWatchsUnitAndLogsThroughTheSession() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let handler = makeHandler()
        #expect(handler.handle(logBench(s, weight: 145, reps: 6)) == .applied)
        let set = s.workout.entries[0].sets[0]
        #expect(set.done && set.reps == 6)
        #expect(abs(set.weightKg - UnitConverter.toKg(145, from: .lb)) < 1e-9)
    }

    @Test func aSetLoggedOnTheWatchIsDoneWhenItWasTappedNotWhenTheTapArrived() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let handler = makeHandler()
        let tapped = clock.now.addingTimeInterval(40)
        clock.now = tapped
        let log = logBench(s, weight: 135)
        clock.now = tapped.addingTimeInterval(90) // the phone wasn't reachable: the tap was queued
        #expect(handler.handle(log) == .applied)
        #expect(s.workout.entries[0].sets[0].completedAt == tapped)
        #expect(s.rest?.startedAt == tapped) // the rest has been running since the set ended
    }

    @Test func aWatchTapFromBeforeTheSetLoggedLastIsDoneNow() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let handler = makeHandler()
        let start = clock.now
        let bench = s.workout.entries[0]
        clock.now = start.addingTimeInterval(100)
        s.logNextSet(entryId: bench.id, weightKg: 60, reps: 8) // on the phone
        let stale = WatchCommand(issuedAt: start.addingTimeInterval(50), action: .logSet(
            workoutId: s.workout.id, entryId: bench.id, setId: bench.sets[1].id, weight: 135, unit: .lb, reps: 8))
        clock.now = start.addingTimeInterval(120)
        #expect(handler.handle(stale) == .applied)
        #expect(s.workout.entries[0].sets[1].completedAt == start.addingTimeInterval(120))
        // So is one from a watch whose clock runs ahead of the phone's.
        let curl = s.workout.entries[2]
        let ahead = WatchCommand(issuedAt: start.addingTimeInterval(125), action: .logSet(
            workoutId: s.workout.id, entryId: curl.id, setId: curl.sets[0].id, weight: 26, unit: .lb, reps: 10))
        clock.now = start.addingTimeInterval(124)
        #expect(handler.handle(ahead) == .applied)
        #expect(s.workout.entries[2].sets[0].completedAt == start.addingTimeInterval(124))
    }

    @Test func addSetAndPauseApplyOnlyToTheRunningWorkout() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let handler = makeHandler()
        let entry = s.workout.entries[0]
        #expect(handler.handle(command(.addSet(workoutId: s.workout.id, entryId: entry.id))) == .applied)
        #expect(s.workout.entries[0].sets.count == entry.sets.count + 1)
        #expect(handler.handle(command(.addSet(workoutId: UUID(), entryId: entry.id))) == .ignored)
        #expect(handler.handle(command(.togglePause(workoutId: s.workout.id))) == .applied)
        #expect(s.isPaused)
        // Finish and start need the environment: without those hooks the defaults refuse.
        #expect(handler.handle(command(.finish(workoutId: s.workout.id))) == .ignored)
        #expect(handler.handle(command(.startRoutine(routineId: UUID()))) == .ignored) // a workout is running
    }

    @Test func anUnchangedWeightKeepsThePlannedKilograms() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        #expect(makeHandler().handle(logBench(s, weight: UnitConverter.fromKg(61.2, to: .lb))) == .applied)
        #expect(s.workout.entries[0].sets[0].weightKg == 61.2)
    }

    @Test func theSameCommandIsAppliedOnceEvenAcrossLaunches() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let cmd = logBench(s, weight: 135)
        #expect(makeHandler().handle(cmd) == .applied)
        // transferUserInfo fallback of the same tap, delivered after a relaunch.
        #expect(makeHandler().handle(cmd) == .duplicate)
        #expect(s.workout.entries[0].sets.filter(\.done).count == 1)
    }

    @Test func outOfRangeValuesAreIgnored() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let handler = makeHandler()
        #expect(handler.handle(logBench(s, weight: .nan)) == .ignored)
        #expect(handler.handle(logBench(s, weight: 5_000, unit: .kg)) == .ignored)
        #expect(handler.handle(logBench(s, weight: 100, reps: -1)) == .ignored)
        #expect(s.workout.entries[0].sets.allSatisfy { !$0.done })
    }

    @Test func restActionsOnlyApplyToTheRestTheWatchSaw() throws {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let handler = makeHandler()
        #expect(handler.handle(logBench(s, weight: 135)) == .applied)
        let rest = try #require(s.rest)
        let old = rest.startedAt.addingTimeInterval(-300)
        #expect(handler.handle(command(.extendRest(workoutId: s.workout.id, entryId: nil, restStartedAt: old,
                                                   seconds: 30))) == .ignored)
        #expect(s.rest == rest)
        #expect(handler.handle(command(.extendRest(workoutId: s.workout.id, entryId: nil, restStartedAt: rest.startedAt,
                                                   seconds: 30))) == .applied)
        #expect(s.rest?.duration == rest.duration + 30)
        #expect(handler.handle(command(.skipRest(workoutId: s.workout.id, entryId: nil,
                                                 restStartedAt: rest.startedAt))) == .applied)
        #expect(s.rest == nil)
    }

    @Test func showExerciseGoesThroughTheSession() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let ids = s.workout.entries.map(\.id)
        #expect(makeHandler().handle(command(.showExercise(workoutId: s.workout.id, fromEntryId: ids[0],
                                                           direction: .next))) == .applied)
        #expect(s.currentEntryId == ids[1])
    }

    @Test func workoutActionsWithoutASessionAreIgnored() {
        let s = Fixture.makeSession(clock)
        #expect(makeHandler().handle(logBench(s, weight: 135)) == .ignored)
    }

    @Test func startTodayOnlyWhenNoWorkoutRuns() {
        let handler = makeHandler()
        #expect(handler.handle(command(.startToday)) == .applied)
        recorder.session = Fixture.makeSession(clock)
        #expect(handler.handle(command(.startToday)) == .ignored)
        #expect(recorder.starts == 1)
    }

    @Test func healthClaimsAreAcceptedForTheRunningWorkoutWithHealthOn() {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        let handler = makeHandler()
        #expect(handler.handle(command(.healthClaim(workoutId: UUID()))) == .ignored)
        recorder.healthEnabled = false
        #expect(handler.handle(command(.healthClaim(workoutId: s.workout.id))) == .ignored)
        recorder.healthEnabled = true
        #expect(handler.handle(command(.healthClaim(workoutId: s.workout.id))) == .applied)
        #expect(recorder.claims == [s.workout.id])
    }

    @Test func aClaimAfterTheWorkoutFinishedIsRejected() throws {
        let s = Fixture.makeSession(clock)
        recorder.session = s
        _ = try s.finish(discardingUndone: true)
        #expect(makeHandler().handle(command(.healthClaim(workoutId: s.workout.id))) == .ignored)
        #expect(recorder.claims.isEmpty)
    }

    @Test func recordedWorkoutsAndStateRequests() {
        let id = UUID()
        let handler = makeHandler()
        #expect(handler.handle(command(.healthRecorded(workoutId: id, averageHeartRate: 120, maxHeartRate: 150)))
            == .applied)
        #expect(recorder.recorded == [id])
        #expect(handler.handle(command(.requestState)) == .stateRequested)
    }
}
