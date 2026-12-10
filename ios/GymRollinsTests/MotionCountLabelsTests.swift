import Foundation
import GymCore
import GymWatchLink
import Testing
@testable import GymRollins

/// The motion export's labels carry what the watch counted for each done set (owner, 2026-12-10), so a corrected
/// count can be told from an accepted one.
@MainActor
@Suite struct MotionCountLabelsTests {
    typealias Fixture = WatchSessionActionTests

    @Test func theExportCarriesWhatTheWatchCountedForEachDoneSet() throws {
        let clock = Fixture.Clock()
        let session = Fixture.makeSession(clock)
        let bench = session.workout.entries[0]
        clock.now = clock.now.addingTimeInterval(60)
        session.logNextSet(entryId: bench.id, weightKg: 60, reps: 8)
        clock.now = clock.now.addingTimeInterval(120)
        session.logNextSet(entryId: bench.id, weightKg: 60, reps: 7)
        let workout = session.workout
        let first = workout.entries[0].sets[0]
        let second = workout.entries[0].sets[1]
        #expect(first.done && second.done)

        // The watch counted 7 for the first set (logged as 8: corrected); it said nothing about the second.
        var counts = RepCountLedger()
        counts.record(RepCountEntry(counted: 7, planned: 8, onWatch: true, at: clock.now), for: first.id)
        counts.record(RepCountEntry(counted: 12, planned: 12, onWatch: true, at: clock.now), for: UUID())

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("motion-labels-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let header = MotionRecordingHeader(workoutId: workout.id, startedAt: workout.startedAt)
        var data = try MotionRecordingCodec.encode(header: header)
        data.append(MotionRecordingCodec.encode([
            MotionSample(time: 0, acceleration: .zero, gravity: .zero, rotation: .zero)
        ]))
        let file = folder.appendingPathComponent(header.fileName)
        try data.write(to: file)

        let labels = MotionRecordingStore.labels(files: [file], workouts: [workout], exerciseName: { $0 },
                                                 now: clock.now, counts: counts)
        #expect(labels.version == 2)
        let sets = try #require(labels.recordings.first?.workout?.sets)
        #expect(sets.map(\.setId) == [first.id, second.id])
        #expect(sets.map(\.reps) == [8, 7])
        #expect(sets[0].watch == counts[first.id])
        #expect(sets[0].watch?.counted == 7)
        #expect(sets[1].watch == nil)

        // Without counts (nothing kept yet) the sets simply have none.
        let plain = MotionRecordingStore.labels(files: [file], workouts: [workout], exerciseName: { $0 },
                                                now: clock.now)
        let plainSets = try #require(plain.recordings.first?.workout?.sets)
        #expect(plainSets.count == 2)
        #expect(plainSets.allSatisfy { $0.watch == nil })
    }
}
