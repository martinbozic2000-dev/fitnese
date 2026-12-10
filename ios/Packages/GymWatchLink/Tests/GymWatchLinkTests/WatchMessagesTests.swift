import Foundation
import Testing
@testable import GymWatchLink

@Suite struct WatchMessagesTests {
    static let start = Date(timeIntervalSince1970: 1_790_000_000.125)

    static func sampleWorkout(rest: Bool = true) -> WatchWorkout {
        WatchWorkout(
            id: UUID(), name: "Push", startedAt: start, pausedSeconds: 30, pausedAt: nil,
            next: WatchNextSet(entryId: UUID(), setId: UUID(), exerciseName: "Barbell Bench Press",
                               setLabel: "Set 3/5", setDetail: "135 lb × 8", canLog: true, weight: 135, reps: 8,
                               grid: WatchLoadGrid(unit: .lb, step: 10, offset: 5)),
            status: "Set 3/5",
            rest: rest ? WatchRest(startedAt: start.addingTimeInterval(600), endsAt: start.addingTimeInterval(720)) : nil,
            hasPrevious: true, hasNext: false, watchRecordsHealth: true)
    }

    @Test func stateRoundTripsThroughTheEnvelope() throws {
        let state = WatchState(sentAt: Self.start, workout: Self.sampleWorkout(),
                               lastEnded: WatchEndedWorkout(workoutId: UUID(), endedAt: Self.start, finished: true,
                                                            watchRecordsHealth: false),
                               today: WatchToday(title: "Push", canStart: true), healthEnabled: true)
        let payload = try WatchEnvelope.encode(state)
        #expect(payload["v"] as? Int == WatchProtocol.version)
        #expect(payload["type"] as? String == "state")
        #expect(try WatchEnvelope.decode(payload) == .state(state))
    }

    @Test(arguments: [
        WatchAction.logSet(workoutId: UUID(), entryId: UUID(), setId: UUID(), weight: 137.5, unit: .lb, reps: 7),
        .extendRest(workoutId: UUID(), entryId: UUID(), restStartedAt: start, seconds: 30),
        .skipRest(workoutId: UUID(), entryId: nil, restStartedAt: start),
        .showExercise(workoutId: UUID(), fromEntryId: UUID(), direction: .previous),
        .showEntry(workoutId: UUID(), entryId: UUID()),
        .startToday,
        .healthClaim(workoutId: UUID()),
        .healthRecorded(workoutId: UUID(), averageHeartRate: 121.5, maxHeartRate: 162),
        .requestState,
        .repCount(workoutId: UUID(), setId: UUID(), counted: 9, planned: 10, onWatch: true),
        .repCount(workoutId: UUID(), setId: UUID(), counted: nil, planned: 12, onWatch: false)
    ])
    func everyCommandRoundTrips(_ action: WatchAction) throws {
        let command = WatchCommand(id: UUID(), issuedAt: Self.start, action: action)
        let payload = try WatchEnvelope.encode(command)
        #expect(payload["type"] as? String == "command")
        #expect(try WatchEnvelope.decode(payload) == .command(command))
    }

    @Test func theExerciseListRoundTripsAndAnOlderPhonesStateHasNone() throws {
        let entry = UUID()
        let base = Self.sampleWorkout()
        let workout = WatchWorkout(
            id: base.id, name: base.name, startedAt: base.startedAt, pausedSeconds: 0, pausedAt: nil, next: base.next,
            status: base.status, rest: nil, hasPrevious: false, hasNext: true, watchRecordsHealth: false,
            exercises: [WatchExerciseRow(id: entry, name: "Smith Bench Press", doneSets: 1, totalSets: 3),
                        WatchExerciseRow(id: UUID(), name: "Pull-Up", doneSets: 0, totalSets: 3)],
            shownEntryId: entry)
        let state = WatchState(sentAt: Self.start, workout: workout, lastEnded: nil, today: nil, healthEnabled: true)
        #expect(try WatchEnvelope.decode(try WatchEnvelope.encode(state)) == .state(state))
        #expect(WatchAction.showEntry(workoutId: workout.id, entryId: entry).workoutId == workout.id)
        // A state from a phone build without the list still decodes.
        let old = try JSONDecoder().decode(WatchWorkout.self, from: try JSONEncoder().encode(base))
        #expect(old.exercises == nil && old.shownEntryId == nil)
    }

    @Test func payloadsAreWatchConnectivityPropertyListTypes() throws {
        let payload = try WatchEnvelope.encode(WatchCommand(action: .startToday))
        // WCSession only carries property-list values: Int, String, Data.
        #expect(PropertyListSerialization.propertyList(payload, isValidFor: .binary))
    }

    @Test func aNewerProtocolVersionIsRejected() throws {
        var payload = try WatchEnvelope.encode(WatchCommand(action: .requestState))
        payload["v"] = WatchProtocol.version + 1
        #expect(throws: WatchEnvelope.DecodingError.unsupportedVersion(WatchProtocol.version + 1)) {
            try WatchEnvelope.decode(payload)
        }
    }

    @Test func malformedPayloadsAreRejected() {
        #expect(throws: WatchEnvelope.DecodingError.malformed) { try WatchEnvelope.decode([:]) }
        #expect(throws: WatchEnvelope.DecodingError.malformed) {
            try WatchEnvelope.decode(["v": 1, "type": "state", "data": Data("{}".utf8)])
        }
        #expect(throws: WatchEnvelope.DecodingError.malformed) {
            try WatchEnvelope.decode(["v": 1, "type": "gossip", "data": Data()])
        }
    }

    @Test func contentEqualityIgnoresTheSendTime() {
        let a = WatchState(sentAt: Self.start, workout: nil, lastEnded: nil, today: nil, healthEnabled: false)
        let b = WatchState(sentAt: Self.start.addingTimeInterval(5), workout: nil, lastEnded: nil, today: nil,
                           healthEnabled: false)
        #expect(a != b)
        #expect(a.hasSameContent(as: b))
    }

    @Test func actionsNameTheirWorkout() {
        let id = UUID()
        #expect(WatchAction.healthClaim(workoutId: id).workoutId == id)
        #expect(WatchAction.skipRest(workoutId: id, entryId: nil, restStartedAt: Self.start).workoutId == id)
        #expect(WatchAction.startToday.workoutId == nil)
        #expect(WatchAction.repCount(workoutId: id, setId: UUID(), counted: nil, planned: 8, onWatch: true)
            .workoutId == id)
    }

    /// A finished exercise goes to the very bottom of the watch's list; the one shown stays put (owner, 2026-12-06).
    @Test func finishedExercisesGoToTheBottom() {
        let a = WatchExerciseRow(id: UUID(), name: "Smith Incline", doneSets: 3, totalSets: 3)
        let b = WatchExerciseRow(id: UUID(), name: "Cable Pulldown", doneSets: 0, totalSets: 3)
        let c = WatchExerciseRow(id: UUID(), name: "Curl", doneSets: 1, totalSets: 3)
        let d = WatchExerciseRow(id: UUID(), name: "Empty", doneSets: 0, totalSets: 0)
        #expect([a, b, c, d].doneLast(shown: b.id).map(\.name) == ["Cable Pulldown", "Curl", "Empty", "Smith Incline"])
        #expect([a, b, c].doneLast(shown: a.id).map(\.name) == ["Smith Incline", "Cable Pulldown", "Curl"])
        #expect([a, b].doneLast(shown: nil).map(\.name) == ["Cable Pulldown", "Smith Incline"])
    }
}
