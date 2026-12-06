import Foundation
import GymCore
import GymData
import Testing
@testable import GymSync

/// A routine item's set plan travels as `set_plan` (sets with a workout set's short keys) and `set_plan_at`: sent only
/// when the item has one, and read back as it was.
@Suite struct SetPlanDTOTests {
    private let writtenAt = SyncDate.parse("2026-12-06T22:19:15.133397Z")!

    private var sets: [PlannedSet] {
        [
            PlannedSet(weightKg: 40, reps: 8, warmup: true),
            PlannedSet(weightKg: UnitConverter.toKg(225, from: .lb), weightLb: 225, reps: 8),
            PlannedSet(weightKg: 80, reps: 10),
        ]
    }

    private func object(_ value: some Encodable) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: SyncJSON.encoder.encode(value)) as? [String: Any])
    }

    @Test func anItemWithASetPlanSendsItAndReadsItBack() throws {
        let item = RoutineExercise(exerciseId: "bench", sets: 2, reps: 10, repsMin: 8, weightKg: 100,
                                   weightSetAt: writtenAt, setPlan: sets, setPlanAt: writtenAt)
        let sent = try object(RoutineExerciseDTO(item, position: 0))
        let plan = try #require(sent["set_plan"] as? [[String: Any]])
        #expect(plan.count == 3)
        #expect(plan[0]["w_kg"] as? Double == 40 && plan[0]["r"] as? Int == 8 && plan[0]["warmup"] as? Bool == true)
        #expect(plan[0]["w_lb"] == nil && plan[1]["w_lb"] as? Double == 225)
        #expect(sent["set_plan_at"] as? String == SyncDate.format(writtenAt))
        #expect(try wire(RoutineExerciseDTO(item, position: 0)).domain == item)
    }

    @Test func anItemWithoutASetPlanSendsNone() throws {
        let item = RoutineExercise(exerciseId: "bench", sets: 3, reps: 10, weightKg: 100)
        let sent = try object(RoutineExerciseDTO(item, position: 0))
        #expect(sent["set_plan"] == nil && sent["set_plan_at"] == nil)
        #expect(try wire(RoutineExerciseDTO(item, position: 0)).domain == item)
    }

    @Test func aRowsSetPlanReadsWithItsDefaults() throws {
        let row = """
            {"id":"c0000000-0000-4000-8000-000000000002","exercise_id":"bench","position":0,"sets":2,"reps":10,
             "mode":"reps","weight_kg":100,"set_plan":[{"w_kg":40,"r":8,"warmup":true},{"w_kg":100,"r":8}],
             "set_plan_at":"2026-12-06T22:19:15.133397Z"}
            """
        let item = try SyncJSON.decoder.decode(RoutineExerciseDTO.self, from: Data(row.utf8)).domain
        #expect(item.setPlan == [PlannedSet(weightKg: 40, reps: 8, warmup: true), PlannedSet(weightKg: 100, reps: 8)])
        #expect(item.setPlanAt == writtenAt)
    }
}
