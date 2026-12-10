import Foundation
import Testing
@testable import GymWatchLink

/// The reps the watch counted, offered on the shown set (automatic rep counting, step 2).
@MainActor
@Suite struct WatchCountedRepsTests {
    final class Clock { var now = Date(timeIntervalSince1970: 1_790_000_000) }

    let clock = Clock()
    let sender = FakeSender()
    let workoutId = UUID()
    let entryId = UUID()
    let setId = UUID()

    func makeModel() -> WatchWorkoutModel {
        WatchWorkoutModel(sender: sender, now: { [clock] in clock.now })
    }

    func state(setId: UUID? = nil, rest: WatchRest? = nil, canLog: Bool = true, pausedAt: Date? = nil,
               startedAgo: TimeInterval = 600, doneSets: Int? = nil) -> WatchState {
        let next = WatchNextSet(entryId: entryId, setId: setId ?? self.setId, exerciseName: "Curl", setLabel: "Set 2/3",
                                setDetail: "10 × 20 kg", canLog: canLog, weight: 20, reps: 10,
                                grid: WatchLoadGrid(unit: .kg, step: 2.5, offset: 0))
        let exercises = doneSets.map { [WatchExerciseRow(id: entryId, name: "Curl", doneSets: $0, totalSets: 3)] }
        let workout = WatchWorkout(id: workoutId, name: "Roke", startedAt: clock.now.addingTimeInterval(-startedAgo),
                                   pausedSeconds: 0, pausedAt: pausedAt, next: next, status: "Set 2/3", rest: rest,
                                   hasPrevious: false, hasNext: true, watchRecordsHealth: false, exercises: exercises)
        return WatchState(sentAt: clock.now, workout: workout, lastEnded: nil, today: nil, healthEnabled: true)
    }

    @Test func theCountReplacesThePlannedRepsAndIsWhatGetsLogged() throws {
        let model = makeModel()
        model.receive(state())
        #expect(model.reps == 10)
        #expect(model.countedReps == nil)
        #expect(!model.showsCountedReps)
        model.setCountedReps(8, for: setId)
        #expect(model.reps == 8)
        #expect(model.countedReps == 8)
        #expect(model.showsCountedReps)
        model.logSet()
        #expect(sender.logs == [.logSet(workoutId: workoutId, entryId: entryId, setId: setId, weight: 20, unit: .kg,
                                        reps: 8)])
    }

    // MARK: What the watch counted goes to the phone

    @Test func aLoggedSetTellsThePhoneWhatWasCountedAndPlanned() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(8, for: setId)
        model.stepReps(by: 1) // the owner's own number is what gets logged; the count is reported as it was
        model.logSet()
        #expect(sender.actions == [
            .logSet(workoutId: workoutId, entryId: entryId, setId: setId, weight: 20, unit: .kg, reps: 9),
            .repCount(workoutId: workoutId, setId: setId, counted: 8, planned: 10, onWatch: true)
        ])
    }

    @Test func aSetWithNothingCountedSaysSo() {
        let model = makeModel()
        model.receive(state())
        model.logSet()
        #expect(sender.counts == [.repCount(workoutId: workoutId, setId: setId, counted: nil, planned: 10,
                                            onWatch: true)])
    }

    @Test func aSetLoggedOnThePhoneStillTellsWhatTheWatchCounted() {
        let model = makeModel()
        model.receive(state(doneSets: 1))
        model.setCountedReps(11, for: setId)
        clock.now += 2
        model.receive(state(setId: UUID(), doneSets: 2)) // done on the phone: the next set shows
        #expect(sender.actions == [.repCount(workoutId: workoutId, setId: setId, counted: 11, planned: 10,
                                             onWatch: false)])
    }

    @Test func theCountIsToldOncePerSet() {
        let model = makeModel()
        model.receive(state(doneSets: 1))
        model.setCountedReps(8, for: setId)
        model.logSet()
        clock.now += 1
        model.receive(state(setId: UUID(), doneSets: 2)) // the phone's answer to the watch's own Log set
        #expect(sender.counts.count == 1)
        #expect(sender.counts.first == .repCount(workoutId: workoutId, setId: setId, counted: 8, planned: 10,
                                                 onWatch: true))
    }

    @Test func anotherExerciseShownWithoutASetDoneTellsNothing() {
        let model = makeModel()
        model.receive(state(doneSets: 1))
        model.setCountedReps(8, for: setId)
        clock.now += 1
        model.receive(state(setId: UUID(), doneSets: 1)) // the owner moved to another exercise
        #expect(sender.sent.isEmpty)
    }

    @Test func theCountOfASetThatCouldNotBeSentIsNotMarkedAsTold() {
        let model = makeModel()
        model.receive(state(canLog: false)) // a timed set: logged on the phone, never counted
        model.logSet()
        #expect(sender.sent.isEmpty)
    }

    @Test func theCountFollowsTheSetAsItGoesOn() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(5, for: setId)
        model.setCountedReps(9, for: setId)
        #expect(model.reps == 9)
        model.setCountedReps(nil, for: setId) // nothing counted any more: the planned reps again
        #expect(model.reps == 10)
        #expect(!model.showsCountedReps)
    }

    @Test func theOwnersChangeWinsOverTheCount() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(8, for: setId)
        model.stepReps(by: 1) // from the counted 8, not the planned 10
        #expect(model.reps == 9)
        #expect(!model.showsCountedReps)
        model.setCountedReps(12, for: setId) // counting goes on, the owner's number stays
        #expect(model.reps == 9)
        #expect(model.countedReps == 12)
    }

    @Test func aChangedWeightKeepsTheCountedReps() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(8, for: setId)
        model.stepWeight(by: 1)
        #expect(model.weight == 22.5)
        #expect(model.reps == 8)
        #expect(model.showsCountedReps)
    }

    @Test func aCountForAnotherSetIsIgnoredAndDroppedWhenTheSetChanges() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(7, for: UUID())
        #expect(model.reps == 10)
        model.setCountedReps(7, for: setId)
        clock.now += 1
        model.receive(state(setId: UUID())) // logged: the next set shows its own planned reps
        #expect(model.reps == 10)
        #expect(model.countedReps == nil)
    }

    @Test func aCountThatMakesNoSenseIsNotOffered() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(0, for: setId)
        #expect(model.reps == 10)
        model.setCountedReps(8, for: setId)
        model.setCountedReps(250, for: setId)
        #expect(model.reps == 10)
    }

    @Test func aSetLoggedOnThePhoneOnlyGetsNoCount() {
        let model = makeModel()
        model.receive(state(canLog: false))
        model.setCountedReps(8, for: setId)
        #expect(model.countedReps == nil)
        #expect(model.countingSeconds(at: clock.now) == nil)
    }

    // MARK: Confirming the counted reps (their own window, owner 2026-12-10)

    @Test func theWindowOpensOnceTheRepsHaveStopped() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(6, for: setId) // the set goes on
        #expect(model.confirmingSetId == nil)
        model.setCountedReps(8, for: setId, lastRepAt: clock.now.addingTimeInterval(-5))
        #expect(model.confirmingSetId == setId)
        #expect(model.reps == 8)
        // Confirmed from the window: logged with the counted reps, and the window isn't asked for again.
        model.logSet()
        #expect(sender.logs == [.logSet(workoutId: workoutId, entryId: entryId, setId: setId, weight: 20, unit: .kg,
                                        reps: 8)])
        #expect(model.confirmingSetId == nil)
        model.closeConfirmation()
        clock.now += 6 // the phone hasn't answered, the same reps are counted again
        model.setCountedReps(8, for: setId, lastRepAt: clock.now.addingTimeInterval(-11))
        #expect(model.confirmingSetId == nil)
    }

    @Test func repsStopAfterFourSecondsOrNearlyTwoOfTheirOwnPeriods() {
        #expect(!WatchWorkoutModel.repsHaveStopped(quiet: 3.9, period: 2))
        #expect(WatchWorkoutModel.repsHaveStopped(quiet: 4, period: 2))
        // Slow reps (4.5 s each): four seconds without one is still inside the set.
        #expect(!WatchWorkoutModel.repsHaveStopped(quiet: 8, period: 4.5))
        #expect(WatchWorkoutModel.repsHaveStopped(quiet: 8.1, period: 4.5))
    }

    @Test func aClosedWindowOpensAgainOnlyForRepsDoneAfterIt() {
        let model = makeModel()
        model.receive(state())
        let firstRun = clock.now.addingTimeInterval(-5)
        model.setCountedReps(5, for: setId, lastRepAt: firstRun)
        #expect(model.confirmingSetId == setId)
        model.closeConfirmation() // put away without confirming: that was no set, or not now
        #expect(model.confirmingSetId == nil)
        #expect(model.reps == 5) // the card still offers the count
        clock.now += 3
        model.setCountedReps(5, for: setId, lastRepAt: firstRun) // the same reps, counted again
        #expect(model.confirmingSetId == nil)
        clock.now += 40
        model.setCountedReps(9, for: setId) // the real set, going on
        #expect(model.confirmingSetId == nil)
        clock.now += 6
        model.setCountedReps(10, for: setId, lastRepAt: clock.now.addingTimeInterval(-5))
        #expect(model.confirmingSetId == setId)
        #expect(model.reps == 10)
    }

    @Test func theCountStaysWhileItWaitsToBeConfirmed() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(8, for: setId, lastRepAt: clock.now.addingTimeInterval(-5))
        model.setCountedReps(nil, for: setId) // the set's motion slid out of the counted stretch
        #expect(model.reps == 8)
        #expect(model.confirmingSetId == setId)
        model.setCountedReps(9, for: setId, lastRepAt: clock.now.addingTimeInterval(-5)) // a newer count still shows
        #expect(model.reps == 9)
        model.closeConfirmation()
        model.setCountedReps(nil, for: setId) // closed: as before, nothing counted means the planned reps
        #expect(model.reps == 10)
    }

    @Test func theOwnersChangeInTheWindowIsWhatGetsLogged() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(8, for: setId, lastRepAt: clock.now.addingTimeInterval(-5))
        model.stepReps(by: -1)
        model.setCountedReps(8, for: setId, lastRepAt: clock.now.addingTimeInterval(-8))
        #expect(model.reps == 7)
        #expect(!model.showsCountedReps)
        model.logSet()
        #expect(sender.logs.last == .logSet(workoutId: workoutId, entryId: entryId, setId: setId, weight: 20,
                                            unit: .kg, reps: 7))
        #expect(sender.counts.last == .repCount(workoutId: workoutId, setId: setId, counted: 8, planned: 10,
                                                onWatch: true), "what was counted, not what he corrected it to")
    }

    @Test func theWindowIsForTheShownSetOnly() {
        let model = makeModel()
        model.receive(state())
        model.setCountedReps(8, for: UUID(), lastRepAt: clock.now.addingTimeInterval(-5))
        #expect(model.confirmingSetId == nil)
        model.setCountedReps(8, for: setId, lastRepAt: clock.now.addingTimeInterval(-5))
        clock.now += 1
        let nextSet = UUID()
        model.receive(state(setId: nextSet)) // logged on the phone: nothing left to confirm
        #expect(model.confirmingSetId == nil)
        // The next set's own reps ask again, also right after the window of the one before closed.
        model.closeConfirmation()
        clock.now += 60
        model.setCountedReps(9, for: nextSet, lastRepAt: clock.now.addingTimeInterval(-5))
        #expect(model.confirmingSetId == nextSet)
    }

    @Test func noWindowForASetThePhoneLogsOrWhileOneIsBeingLogged() {
        let model = makeModel()
        model.receive(state(canLog: false))
        model.setCountedReps(8, for: setId, lastRepAt: clock.now.addingTimeInterval(-5))
        #expect(model.confirmingSetId == nil)
        clock.now += 1
        model.receive(state())
        model.logSet() // ✓ on the card, before the window opened
        model.setCountedReps(8, for: setId, lastRepAt: clock.now.addingTimeInterval(-5))
        #expect(model.confirmingSetId == nil)
    }

    // MARK: The stretch a set is counted in

    @Test func countingStartsWhenTheSetBeforeWasLogged() {
        let model = makeModel()
        #expect(model.countingSince == nil)
        #expect(model.countingSeconds(at: clock.now) == nil)
        // No set yet: from the workout's start, at most three minutes back.
        model.receive(state(startedAgo: 40))
        #expect(model.countingSince == clock.now.addingTimeInterval(-40))
        #expect(model.countingSeconds(at: clock.now) == 40)
        clock.now += 1
        model.receive(state(startedAgo: 601))
        #expect(model.countingSeconds(at: clock.now) == WatchWorkoutModel.countingWindow)
        // A rest: it started with the last logged set.
        clock.now += 1
        let restStart = clock.now.addingTimeInterval(-75)
        model.receive(state(rest: WatchRest(startedAt: restStart, endsAt: restStart.addingTimeInterval(90))))
        #expect(model.countingSince == restStart)
        #expect(model.countingSeconds(at: clock.now) == 75)
    }

    @Test func aSetLoggedAMomentAgoIsNotCountedYet() {
        let model = makeModel()
        let restStart = clock.now.addingTimeInterval(-4)
        model.receive(state(rest: WatchRest(startedAt: restStart, endsAt: restStart.addingTimeInterval(90))))
        #expect(model.countingSeconds(at: clock.now) == nil)
        #expect(model.countingSeconds(at: clock.now.addingTimeInterval(6)) == 10)
    }

    @Test func withoutARestTheWatchsOwnLogOrTheDoneSetsSayWhenTheLastSetWas() {
        let model = makeModel()
        model.receive(state(doneSets: 1))
        clock.now += 100
        model.logSet()
        let logged = clock.now
        #expect(model.countingSince == logged)
        // The phone logged the next one (no rest: skipped); the watch learns it from the done sets growing.
        clock.now += 60
        model.receive(state(setId: UUID(), doneSets: 2))
        clock.now += 50
        model.receive(state(setId: UUID(), doneSets: 3))
        #expect(model.countingSince == clock.now)
        clock.now += 20
        model.receive(state(setId: UUID(), doneSets: 3)) // another exercise shown: nothing was logged
        #expect(model.countingSince == clock.now.addingTimeInterval(-20))
    }

    @Test func aPausedWorkoutIsNotCounted() {
        let model = makeModel()
        model.receive(state(pausedAt: clock.now.addingTimeInterval(-5)))
        #expect(model.countingSeconds(at: clock.now) == nil)
    }
}
