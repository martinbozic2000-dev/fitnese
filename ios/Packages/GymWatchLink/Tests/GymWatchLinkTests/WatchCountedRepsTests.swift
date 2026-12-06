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
        #expect(sender.actions == [.logSet(workoutId: workoutId, entryId: entryId, setId: setId, weight: 20, unit: .kg,
                                           reps: 8)])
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
