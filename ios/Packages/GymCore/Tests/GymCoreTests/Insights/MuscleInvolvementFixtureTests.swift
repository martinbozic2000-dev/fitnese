import Foundation
import Testing
@testable import GymCore

/// fixtures/involvement.json: the whole bundled library and some custom exercises, the same on the MCP server.
struct MuscleInvolvementFixtureTests {
    struct Doc: Decodable {
        struct Custom: Decodable { let n, bp, expected: String }
        let custom: [Custom]
        let library: [String: String]
    }

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    static func text(_ exercise: Exercise) -> String {
        MuscleInvolvement.of(exercise).map { "\($0.group.rawValue):\(Int(($0.weight * 100).rounded()))" }
            .joined(separator: ",")
    }

    @Test func everyLibraryExerciseMatches() throws {
        let doc = try JSONDecoder().decode(
            Doc.self, from: Data(contentsOf: Self.root.appendingPathComponent("fixtures/involvement.json")))
        let library = try JSONDecoder().decode(
            [Exercise].self,
            from: Data(contentsOf: Self.root.appendingPathComponent("ios/GymRollins/Resources/exercises.json")))
        #expect(library.count == doc.library.count)
        for exercise in library {
            #expect(Self.text(exercise) == doc.library[exercise.id], "\(exercise.id) \(exercise.name)")
        }
    }

    @Test func customExercisesMatch() throws {
        let doc = try JSONDecoder().decode(
            Doc.self, from: Data(contentsOf: Self.root.appendingPathComponent("fixtures/involvement.json")))
        #expect(doc.custom.count >= 10)
        for c in doc.custom {
            let exercise = Exercise(id: "custom", name: c.n, bodyPart: c.bp, equipment: "", target: c.bp,
                                    isCustom: true)
            #expect(Self.text(exercise) == c.expected, "\(c.n)")
        }
    }
}
