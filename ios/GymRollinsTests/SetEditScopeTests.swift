import Foundation
import GymCore
import Testing
@testable import GymRollins

/// "Vse serije / Samo ta serija" above the keyboard: a typed weight carries to the later sets, or stays on its set.
@Suite struct SetEditScopeTests {
    private let sets = [WorkoutSet(weightKg: 60, reps: 8), WorkoutSet(weightKg: 60, reps: 8),
                        WorkoutSet(weightKg: 60, reps: 8)]

    private func applied(_ edit: SetEdit) -> [Double] {
        let changes = edit.changes
        return sets.map { set in (changes[set.id].map { $0(set) } ?? set).weightKg }
    }

    @Test func allSetsTakeTheWeightByDefault() throws {
        let edit = try #require(SetEdit(field: .weight(sets[0].id), sets: sets, unit: .kg)).typing("65")
        #expect(edit.carries && edit.hasFollowers)
        #expect(applied(edit) == [65, 65, 65])
    }

    @Test func thisSetOnlyLeavesTheLaterSets() throws {
        let edit = try #require(SetEdit(field: .weight(sets[0].id), sets: sets, unit: .kg, carries: false))
            .typing("65")
        #expect(applied(edit) == [65, 60, 60])
    }

    @Test func switchingMidEditPutsTheLaterSetsBackOrCarriesAgain() throws {
        let edit = try #require(SetEdit(field: .weight(sets[1].id), sets: sets, unit: .kg)).typing("70")
        #expect(applied(edit) == [60, 70, 70])
        #expect(applied(edit.carrying(false)) == [60, 70, 60])
        #expect(applied(edit.carrying(false).typing("72").carrying(true)) == [60, 72, 72])
    }
}
