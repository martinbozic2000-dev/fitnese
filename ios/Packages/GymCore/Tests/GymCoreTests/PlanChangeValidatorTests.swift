import Foundation
import Testing
@testable import GymCore

private struct Fixture: Decodable {
    struct Case: Decodable {
        struct V: Decodable, Hashable { let changeId: String?; let field: String }
        let name: String
        let proposal: PlanProposal
        let violations: [V]
    }
    /// The owner's date the fixture's `today` changes are checked against.
    let today: String
    let library: [String]
    let plan: PlanSnapshot
    let cases: [Case]
}

@Suite struct PlanChangeValidatorTests {
    fileprivate static let fixture: Fixture = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // GymCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // GymCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // ios
            .deletingLastPathComponent() // app
            .appendingPathComponent("fixtures/plan-changes.json")
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }()

    @Test(arguments: PlanChangeValidatorTests.fixture.cases.map(\.name))
    func sharedFixture(caseName: String) throws {
        let fx = Self.fixture
        let testCase = try #require(fx.cases.first { $0.name == caseName })
        let library = Set(fx.library)
        let validator = PlanChangeValidator(plan: fx.plan, exerciseExists: { library.contains($0) }, today: fx.today)
        let got = Set(validator.validate(testCase.proposal).map { Fixture.Case.V(changeId: $0.changeId, field: $0.field) })
        #expect(got == Set(testCase.violations))
    }

    @Test func tooManyChanges() {
        let changes = (0..<26).map { PlanChange(id: "c\($0)", type: .sets, routineId: "push", exerciseId: "bench", sets: 3) }
        let validator = PlanChangeValidator(plan: Self.fixture.plan, exerciseExists: { _ in true })
        let got = validator.validate(PlanProposal(summary: "Many", changes: changes))
        #expect(got.contains { $0.field == "changes" })
    }

    @Test func routineLimit() {
        let adds = (0..<5).map { PlanChange(id: "a\($0)", type: .addRoutine, routineId: "r\($0)", name: "R\($0)") }
        let validator = PlanChangeValidator(plan: Self.fixture.plan, exerciseExists: { _ in true })
        let got = validator.validate(PlanProposal(summary: "Lots", changes: adds))
        #expect(got.contains { $0.changeId == "a4" && $0.field == "routineId" })
    }

    @Test func changeTypeJSONNames() throws {
        let data = try JSONEncoder().encode(PlanChangeType.swapExercise)
        #expect(String(decoding: data, as: UTF8.self) == "\"swap-exercise\"")
        let setPlan = try JSONEncoder().encode(PlanChangeType.setPlan)
        #expect(String(decoding: setPlan, as: UTF8.self) == "\"set-plan\"")
    }

    /// The server's JSON: a set without `warmup` is a working set, and a pound number that isn't its kg is dropped.
    @Test func aSetPlanChangeDecodesItsSets() throws {
        let json = #"""
        {"id":"c1","type":"set-plan","routineId":"push","exerciseId":"bench","setPlan":[
          {"weightKg":40,"reps":8,"warmup":true},
          {"weightKg":20.41165665,"weightLb":45,"reps":8},
          {"weightKg":20.3,"weightLb":45,"reps":5,"warmup":false}]}
        """#
        let change = try JSONDecoder().decode(PlanChange.self, from: Data(json.utf8))
        #expect(change.type == .setPlan)
        #expect(change.setPlan == [
            PlannedSet(weightKg: 40, reps: 8, warmup: true),
            PlannedSet(weightKg: 20.41165665, weightLb: 45, reps: 8),
            PlannedSet(weightKg: 20.3, reps: 5),
        ])
        #expect(change.setPlan?[1].weightLb == 45 && change.setPlan?[2].weightLb == nil)
        let back = try JSONDecoder().decode(PlanChange.self, from: JSONEncoder().encode(change))
        #expect(back == change)
    }

    /// A set without its kg can't be planned: the strict decoder refuses the change (the server always fills kg).
    @Test func aSetWithoutKgDoesNotDecode() {
        let json = #"{"id":"c1","type":"set-plan","routineId":"push","exerciseId":"bench","setPlan":[{"reps":8}]}"#
        #expect(throws: (any Error).self) { try JSONDecoder().decode(PlanChange.self, from: Data(json.utf8)) }
    }
}
