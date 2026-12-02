import Foundation
import Testing
@testable import GymCore

@Suite struct SetKindTests {
    private func set(_ kind: SetKind, kg: Double = 60, done: Bool = false) -> WorkoutSet {
        WorkoutSet(weightKg: kg, reps: 8, done: done).with(kind: kind)
    }

    @Test func kindRoundTripsThroughTheSet() {
        for kind in SetKind.allCases {
            #expect(set(kind).kind == kind)
        }
        let drop = set(.drop)
        #expect(drop.style == .drop && !drop.warmup)
        let warm = set(.warmup)
        #expect(warm.warmup && warm.style == nil)
    }

    @Test func aWarmupNeverKeepsAStyle() {
        let s = WorkoutSet(weightKg: 20, reps: 10, warmup: true, style: .drop)
        #expect(s.style == nil && s.kind == .warmup)
    }

    @Test func changingKindKeepsEverythingElse() {
        let done = WorkoutSet(weightKg: 50, weightLb: nil, reps: 9, done: true, rir: 2, multiplier: 2,
                              completedAt: Date(timeIntervalSince1970: 1_000))
        let drop = done.with(kind: .drop)
        #expect(drop.id == done.id && drop.done && drop.rir == 2 && drop.multiplier == 2 && drop.reps == 9)
        #expect(drop.completedAt == done.completedAt)
        #expect(drop.with(kind: .working) == done)
    }

    @Test func workingSetsAreNumberedWithoutWarmupsDropsAndCooldowns() {
        let sets = [set(.warmup), set(.warmup), set(.working), set(.drop), set(.working), set(.drop), set(.working),
                    set(.cooldown)]
        let ordinals = SetOrdinal.ordinals(for: sets)
        #expect(ordinals == [.warmup(1), .warmup(2), .working(1), .drop(1), .working(2), .drop(2), .working(3),
                             .cooldown(1)])
        #expect(ordinals.map(\.badge) == ["WU", "WU", "1", "D", "2", "D", "3", "CD"])
        #expect(ordinals.map(\.workingPosition) == [nil, nil, 1, nil, 2, nil, 3, nil])
        #expect(ordinals.map(\.kind) == sets.map(\.kind))
    }

    @Test func warmupsAndDropSetsHaveNoRestBefore() {
        #expect(!SetKind.warmup.restsBefore)
        #expect(!SetKind.drop.restsBefore)
        #expect(SetKind.working.restsBefore)
        #expect(SetKind.cooldown.restsBefore)
    }

    @Test func restAfterALoggedSetIsTheRestBeforeTheNextSet() {
        func entry(_ sets: [WorkoutSet]) -> WorkoutEntry { WorkoutEntry(exerciseId: "bench", sets: sets) }
        #expect(entry([set(.warmup, done: true), set(.warmup), set(.working)]).restBeforeNextSet == .noRest)
        #expect(entry([set(.warmup, done: true), set(.working)]).restBeforeNextSet == .afterWarmup)
        #expect(entry([set(.working, done: true), set(.working)]).restBeforeNextSet == .working)
        #expect(entry([set(.working, done: true), set(.drop), set(.working)]).restBeforeNextSet == .noRest)
        #expect(entry([set(.working, done: true), set(.drop, done: true), set(.working)]).restBeforeNextSet == .working)
        #expect(entry([set(.working, done: true), set(.cooldown)]).restBeforeNextSet == .working)
        #expect(entry([set(.working, done: true)]).restBeforeNextSet == .noRest)
    }

    @Test func theTableShowsTheRestBeforeEachSet() {
        let sets = [set(.warmup), set(.warmup), set(.working), set(.drop), set(.working), set(.cooldown)]
        #expect(sets.indices.map { RestBefore.of(sets, at: $0) }
            == [.noRest, .noRest, .afterWarmup, .noRest, .working, .working])
        #expect(RestBefore.of([set(.working)], at: 0) == .working)
        #expect(RestBefore.of([set(.working)], at: 3) == .noRest)
    }

    @Test func editsCarryOnlyIntoLaterWorkingSets() {
        let sets = [set(.working), set(.drop, kg: 40), set(.working), set(.cooldown), set(.working)]
        #expect(SetCarry.following(sets, edited: sets[0].id, value: \.weightKg) == [sets[2].id, sets[4].id])
        #expect(SetCarry.following(sets, edited: sets[1].id, value: \.weightKg).isEmpty)
    }

    @Test func addSetCopiesTheLastWorkingSetNotADropSet() {
        let sets = [set(.working, kg: 100, done: true), set(.drop, kg: 60, done: true)]
        let e = WorkoutEntry(exerciseId: "bench", sets: sets)
        let w = Workout(startedAt: Date(timeIntervalSince1970: 0), name: "W", entries: [e])
        let added = w.appendingSet(entryId: e.id).entries[0].sets.last
        #expect(added?.weightKg == 100 && added?.kind == .working && added?.done == false)
    }

    @Test func styleSurvivesCodingAndAnUnknownOneReadsAsPlain() throws {
        let drop = set(.drop)
        let data = try JSONEncoder().encode(drop)
        #expect(try JSONDecoder().decode(WorkoutSet.self, from: data) == drop)
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["style"] = "giant"
        let unknown = try JSONDecoder().decode(WorkoutSet.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(unknown.style == nil && unknown.kind == .working)
        json["style"] = nil
        let old = try JSONDecoder().decode(WorkoutSet.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.kind == .working)
    }
}
