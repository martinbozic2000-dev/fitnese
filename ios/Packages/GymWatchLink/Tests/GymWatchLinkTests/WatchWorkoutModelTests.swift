import Foundation
import Testing
@testable import GymWatchLink

@MainActor
final class FakeSender: WatchCommandSending {
    var isReachable = true
    var sent: [(command: WatchCommand, reachableOnly: Bool)] = []

    func send(_ command: WatchCommand, reachableOnly: Bool) -> Bool {
        guard isReachable || !reachableOnly else { return false }
        sent.append((command, reachableOnly))
        return true
    }

    var actions: [WatchAction] { sent.map(\.command.action) }

    /// The Log set commands alone (each is followed by what the watch counted for the set, `repCount`).
    var logs: [WatchAction] {
        actions.filter {
            if case .logSet = $0 { return true }
            return false
        }
    }

    /// What the watch told the phone it counted, set by set.
    var counts: [WatchAction] {
        actions.filter {
            if case .repCount = $0 { return true }
            return false
        }
    }
}

@MainActor
@Suite struct WatchWorkoutModelTests {
    final class Clock { var now = Date(timeIntervalSince1970: 1_790_000_000) }

    let clock = Clock()
    let sender = FakeSender()
    let workoutId = UUID()
    let entryId = UUID()
    let setId = UUID()

    func makeModel() -> WatchWorkoutModel {
        WatchWorkoutModel(sender: sender, now: { [clock] in clock.now })
    }

    func state(setId: UUID? = nil, rest: WatchRest? = nil, sentAt: Date? = nil, canLog: Bool = true,
               pausedAt: Date? = nil) -> WatchState {
        let next = WatchNextSet(entryId: entryId, setId: setId ?? self.setId, exerciseName: "Bench", setLabel: "Set 1/3",
                                setDetail: "135 lb × 8", canLog: canLog, weight: 135, reps: 8,
                                grid: WatchLoadGrid(unit: .lb, step: 10, offset: 5))
        let workout = WatchWorkout(id: workoutId, name: "Push", startedAt: clock.now.addingTimeInterval(-600),
                                   pausedSeconds: 60, pausedAt: pausedAt, next: next, status: "Set 1/3", rest: rest,
                                   hasPrevious: false, hasNext: true, watchRecordsHealth: false)
        return WatchState(sentAt: sentAt ?? clock.now, workout: workout, lastEnded: nil, today: nil, healthEnabled: true)
    }

    @Test func logSetSendsThePlannedValuesWithTheSetIds() throws {
        let model = makeModel()
        model.receive(state())
        model.logSet()
        let action = try #require(sender.actions.first)
        #expect(action == .logSet(workoutId: workoutId, entryId: entryId, setId: setId, weight: 135, unit: .lb, reps: 8))
        #expect(sender.sent.first?.reachableOnly == false) // queued when the phone isn't reachable
    }

    @Test func heartRateGoesToThePhoneThrottledAndOnlyWhileInReach() {
        let model = makeModel()
        model.heartRateMeasured(120)
        #expect(sender.sent.isEmpty, "no workout yet")
        model.receive(state())
        model.heartRateMeasured(120.4)
        #expect(sender.actions == [.heartRate(workoutId: workoutId, bpm: 120)])
        #expect(sender.sent.last?.reachableOnly == true)
        clock.now = clock.now.addingTimeInterval(2)
        model.heartRateMeasured(131)
        #expect(sender.sent.count == 1, "within 5 s")
        clock.now = clock.now.addingTimeInterval(4)
        model.heartRateMeasured(131)
        #expect(sender.actions.last == .heartRate(workoutId: workoutId, bpm: 131))
        clock.now = clock.now.addingTimeInterval(6)
        model.heartRateMeasured(131)
        #expect(sender.sent.count == 2, "unchanged: not again before 15 s")
        clock.now = clock.now.addingTimeInterval(10)
        model.heartRateMeasured(131)
        #expect(sender.sent.count == 3, "unchanged, but 16 s on: sent so the phone knows it's current")
        sender.isReachable = false
        clock.now = clock.now.addingTimeInterval(10)
        model.heartRateMeasured(140)
        #expect(sender.sent.count == 3, "out of reach: dropped, never queued")
    }

    @Test func crownEditsAreLoggedAndResetForTheNextSet() throws {
        let model = makeModel()
        model.receive(state())
        model.stepWeight(by: 1)
        model.stepReps(by: -2)
        #expect(model.weight == 145)
        #expect(model.reps == 6)
        model.logSet()
        #expect(sender.actions.first == .logSet(workoutId: workoutId, entryId: entryId, setId: setId, weight: 145,
                                                unit: .lb, reps: 6))
        model.receive(state(setId: UUID(), sentAt: clock.now.addingTimeInterval(1)))
        #expect(model.weight == 135)
        #expect(model.reps == 8)
    }

    @Test func aDoubleTapLogsOnceUntilThePhoneAnswers() {
        let model = makeModel()
        model.receive(state())
        model.logSet()
        model.logSet()
        #expect(sender.logs.count == 1)
        #expect(model.isLogging)
        clock.now = clock.now.addingTimeInterval(WatchWorkoutModel.pendingTimeout + 1)
        model.logSet() // the phone never answered: allow a retry (the phone ignores a duplicate anyway)
        #expect(sender.logs.count == 2)
        #expect(sender.sent.count == 3, "and the set's count went to the phone once, with the first tap")
    }

    @Test func thePhonesAnswerEndsTheWaitEvenWhenTheTapDidntApply() {
        let model = makeModel()
        model.receive(state())
        model.logSet()
        #expect(model.isLogging)
        model.receive(state(sentAt: clock.now.addingTimeInterval(1))) // same set: the phone ignored it
        #expect(!model.isLogging)
    }

    @Test func nonRepsSetsCantBeLoggedFromTheWatch() {
        let model = makeModel()
        model.receive(state(canLog: false))
        model.logSet()
        #expect(sender.sent.isEmpty)
    }

    @Test func restActionsCarryTheRestTheyAppliedTo() {
        let model = makeModel()
        let rest = WatchRest(startedAt: clock.now, endsAt: clock.now.addingTimeInterval(90))
        model.receive(state(rest: rest))
        model.addRest()
        model.skipRest()
        #expect(sender.actions == [
            .extendRest(workoutId: workoutId, entryId: entryId, restStartedAt: rest.startedAt,
                        seconds: WatchWorkoutModel.extraRest),
            .skipRest(workoutId: workoutId, entryId: entryId, restStartedAt: rest.startedAt)
        ])
    }

    @Test func restActionsNeedARunningRest() {
        let model = makeModel()
        model.receive(state())
        model.addRest()
        model.skipRest()
        #expect(sender.sent.isEmpty)
    }

    @Test func exerciseNavigationNamesTheShownEntry() {
        let model = makeModel()
        model.receive(state())
        model.show(.next)
        model.show(.previous) // no previous exercise: nothing sent
        #expect(sender.actions == [.showExercise(workoutId: workoutId, fromEntryId: entryId, direction: .next)])
    }

    @Test func tappingAnotherExerciseAsksThePhoneToShowIt() {
        let model = makeModel()
        model.receive(state())
        let other = UUID()
        model.show(entryId: other)
        model.show(entryId: entryId) // already shown: nothing sent
        #expect(sender.actions == [.showEntry(workoutId: workoutId, entryId: other)])
    }

    @Test func startTodayNeedsAReachablePhone() {
        let model = makeModel()
        sender.isReachable = false
        model.startToday()
        #expect(sender.sent.isEmpty)
        #expect(model.notice == WatchWorkoutModel.openPhoneNotice)
        sender.isReachable = true
        model.startToday()
        #expect(sender.actions == [.startToday])
        #expect(sender.sent.first?.reachableOnly == true)
        #expect(model.notice == nil)
    }

    @Test func olderStatesAreIgnored() {
        let model = makeModel()
        model.receive(state(sentAt: clock.now))
        model.receive(WatchState(sentAt: clock.now.addingTimeInterval(-5), workout: nil, lastEnded: nil, today: nil,
                                 healthEnabled: false))
        #expect(model.workout?.id == workoutId)
    }

    // MARK: Double tap (thumb and index finger) logs the next set

    @Test func aDoubleTapGestureIsOffWhileTheRestCountsDown() {
        let model = makeModel()
        let start = clock.now
        // Nothing logged yet (the first set of the workout): it works straight away.
        model.receive(state())
        #expect(model.doubleTapArmsAt == nil)
        #expect(model.isDoubleTapArmed(at: start))
        // A set was logged and its 90 s rest runs: off until the rest is over.
        model.receive(state(setId: UUID(), rest: WatchRest(startedAt: start, endsAt: start.addingTimeInterval(90)),
                            sentAt: start.addingTimeInterval(1)))
        #expect(model.doubleTapArmsAt == start.addingTimeInterval(90))
        #expect(!model.isDoubleTapArmed(at: start.addingTimeInterval(30)))
        #expect(!model.isDoubleTapArmed(at: start.addingTimeInterval(89)))
        #expect(model.isDoubleTapArmed(at: start.addingTimeInterval(90)))
        #expect(model.isDoubleTapArmed(at: start.addingTimeInterval(140))) // the rest runs on past its end
    }

    @Test func aLongerRestKeepsItOffLongerAndASkippedOneOnlyForTheGap() {
        let model = makeModel()
        let start = clock.now
        let next = UUID()
        model.receive(state(setId: next, rest: WatchRest(startedAt: start, endsAt: start.addingTimeInterval(120))))
        #expect(!model.isDoubleTapArmed(at: start.addingTimeInterval(100)))
        // "+30 s" on the watch or the phone.
        model.receive(state(setId: next, rest: WatchRest(startedAt: start, endsAt: start.addingTimeInterval(150)),
                            sentAt: start.addingTimeInterval(5)))
        #expect(!model.isDoubleTapArmed(at: start.addingTimeInterval(130)))
        #expect(model.isDoubleTapArmed(at: start.addingTimeInterval(150)))
    }

    @Test func withoutARestItWaitsOutTheGapAfterTheLastSet() {
        let model = makeModel()
        let start = clock.now
        model.receive(state())
        model.logSet() // a warm-up or drop set: no rest follows
        clock.now = start.addingTimeInterval(1)
        model.receive(state(setId: UUID()))
        #expect(model.doubleTapArmsAt == start.addingTimeInterval(WatchWorkoutModel.doubleTapGap))
        #expect(!model.isDoubleTapArmed(at: start.addingTimeInterval(19)))
        #expect(model.isDoubleTapArmed(at: start.addingTimeInterval(20)))
        // A rest that was skipped a few seconds in leaves only the gap too.
        clock.now = start.addingTimeInterval(60)
        model.logSet()
        clock.now = start.addingTimeInterval(61)
        model.receive(state(setId: UUID(), rest: WatchRest(startedAt: start.addingTimeInterval(60),
                                                           endsAt: start.addingTimeInterval(180))))
        model.receive(state(setId: UUID(), sentAt: start.addingTimeInterval(66)))
        #expect(!model.isDoubleTapArmed(at: start.addingTimeInterval(70)))
        #expect(model.isDoubleTapArmed(at: start.addingTimeInterval(80)))
    }

    @Test func itNeverLogsWhatTheWatchCantLogOrIsAlreadyLogging() {
        let model = makeModel()
        #expect(!model.isDoubleTapArmed(at: clock.now)) // no workout
        model.receive(state(canLog: false)) // a timed set: logged on the phone
        #expect(!model.isDoubleTapArmed(at: clock.now))
        model.receive(state(sentAt: clock.now.addingTimeInterval(1)))
        model.logSet()
        #expect(!model.isDoubleTapArmed(at: clock.now.addingTimeInterval(60))) // the phone hasn't answered
    }

    @Test func aNewWorkoutStartsArmed() {
        let model = makeModel()
        model.receive(state())
        model.logSet()
        clock.now = clock.now.addingTimeInterval(5)
        model.receive(WatchState(sentAt: clock.now, workout: nil, lastEnded: nil, today: nil, healthEnabled: true))
        #expect(model.lastLogSentAt == nil)
        clock.now = clock.now.addingTimeInterval(5)
        model.receive(state(sentAt: clock.now))
        #expect(model.isDoubleTapArmed(at: clock.now))
    }

    @Test func restCountdownAndOneHapticPerRest() {
        let model = makeModel()
        let rest = WatchRest(startedAt: clock.now, endsAt: clock.now.addingTimeInterval(90))
        model.receive(state(rest: rest))
        #expect(model.restRemaining(at: clock.now.addingTimeInterval(30)) == 60)
        #expect(!model.takeRestFinished(at: clock.now.addingTimeInterval(89)))
        #expect(model.takeRestFinished(at: clock.now.addingTimeInterval(90)))
        #expect(!model.takeRestFinished(at: clock.now.addingTimeInterval(95)))
        #expect(model.restRemaining(at: clock.now.addingTimeInterval(95)) == nil)
    }

    @Test func aSkippedRestNeverBuzzes() {
        let model = makeModel()
        let rest = WatchRest(startedAt: clock.now, endsAt: clock.now.addingTimeInterval(90))
        model.receive(state(rest: rest))
        model.receive(state(sentAt: clock.now.addingTimeInterval(10)))
        #expect(!model.takeRestFinished(at: clock.now.addingTimeInterval(100)))
    }

    @Test func workoutClockExcludesPauses() {
        let model = makeModel()
        model.receive(state())
        #expect(model.elapsed(at: clock.now) == 540) // 600 s since start − 60 s paused
        let pausedAt = clock.now.addingTimeInterval(-100)
        model.receive(state(sentAt: clock.now.addingTimeInterval(1), pausedAt: pausedAt))
        #expect(model.elapsed(at: clock.now.addingTimeInterval(500)) == 440) // frozen at the pause
    }

    @Test func healthMessagesAreQueued() {
        let model = makeModel()
        model.sendHealthClaim(workoutId: workoutId)
        model.sendHealthRecorded(workoutId: workoutId, averageHeartRate: 120, maxHeartRate: 160)
        #expect(sender.actions == [.healthClaim(workoutId: workoutId),
                                   .healthRecorded(workoutId: workoutId, averageHeartRate: 120, maxHeartRate: 160)])
        #expect(sender.sent.allSatisfy { !$0.reachableOnly })
    }
}
