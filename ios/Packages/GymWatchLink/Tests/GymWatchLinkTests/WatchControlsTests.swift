import Foundation
import Testing
@testable import GymWatchLink

/// The watch's workout controls (Dodaj serijo, Pavza, Končaj), Predloge, and the set list in the state.
@MainActor
@Suite struct WatchControlsTests {
    let sender = FakeSender()
    let workoutId = UUID()
    let entryId = UUID()
    let now = Date(timeIntervalSince1970: 1_790_000_000)

    func state(next: Bool = true, sentAt: Date? = nil) -> WatchState {
        let nextSet = WatchNextSet(entryId: entryId, setId: UUID(), exerciseName: "Bench", setLabel: "Set 2/3",
                                   setDetail: "100 kg × 8", canLog: true, weight: 100, reps: 8,
                                   grid: WatchLoadGrid(unit: .kg, step: 2.5, offset: 0))
        let rows = [WatchSetRow(id: UUID(), label: "1", detail: "8 × 100 kg", done: true)]
        let workout = WatchWorkout(id: workoutId, name: "Push", startedAt: now, pausedSeconds: 0, pausedAt: nil,
                                   next: next ? nextSet : nil, status: "Set 2/3", rest: nil, hasPrevious: false,
                                   hasNext: true, watchRecordsHealth: false, exerciseName: "Bench", sets: rows,
                                   exerciseNumber: 1, exerciseCount: 4, liftedTotal: 800, unit: .kg)
        return WatchState(sentAt: sentAt ?? now, workout: workout, lastEnded: nil, today: nil, healthEnabled: true,
                          weekWorkouts: 2, routines: [WatchRoutine(id: UUID(), name: "upper 2", exerciseCount: 6)])
    }

    @Test func controlsNameTheWorkoutAndTheShownExercise() {
        let model = WatchWorkoutModel(sender: sender, now: { [now] in now })
        model.receive(state())
        model.addSet()
        model.togglePause()
        model.finish()
        #expect(sender.actions == [.addSet(workoutId: workoutId, entryId: entryId), .togglePause(workoutId: workoutId),
                                   .finish(workoutId: workoutId)])
    }

    @Test func addSetStillWorksOnceEverySetIsDone() {
        let model = WatchWorkoutModel(sender: sender, now: { [now] in now })
        model.receive(state())
        model.receive(state(next: false, sentAt: now.addingTimeInterval(1)))
        model.addSet()
        #expect(sender.actions == [.addSet(workoutId: workoutId, entryId: entryId)])
    }

    @Test func startingARoutineNeedsAReachablePhone() {
        let model = WatchWorkoutModel(sender: sender, now: { [now] in now })
        let id = UUID()
        sender.isReachable = false
        model.start(routineId: id)
        #expect(sender.actions.isEmpty)
        #expect(model.notice == WatchWorkoutModel.openPhoneNotice)
        sender.isReachable = true
        model.start(routineId: id)
        #expect(sender.actions == [.startRoutine(routineId: id)])
        #expect(model.notice == nil)
    }

    @Test func theNewFieldsRoundTripAndOldPayloadsStillDecode() throws {
        let original = state()
        let decoded = try JSONDecoder().decode(WatchState.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
        // A state from a phone that predates them: the new fields are simply nil.
        let old = WatchState(sentAt: now, workout: nil, lastEnded: nil, today: nil, healthEnabled: false)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        json.removeValue(forKey: "weekWorkouts")
        json.removeValue(forKey: "routines")
        let data = try JSONSerialization.data(withJSONObject: json)
        let fromOld = try JSONDecoder().decode(WatchState.self, from: data)
        #expect(fromOld.routines == nil && fromOld.weekWorkouts == nil)
    }
}
