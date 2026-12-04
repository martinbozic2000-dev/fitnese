import Foundation
import GymCore
import SwiftData

@MainActor
public final class CustomExerciseRepository {
    private let context: ModelContext
    private let now: () -> Date

    public init(context: ModelContext, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.now = now
    }

    public func all() throws -> [Exercise] {
        try context.fetch(FetchDescriptor<CustomExerciseRecord>(predicate: #Predicate { $0.deletedAt == nil },
                                                                sortBy: [SortDescriptor(\.name)]))
            .map { Exercise(id: $0.id, name: $0.name, bodyPart: $0.bodyPart, equipment: $0.equipment, target: $0.target,
                            isCustom: true, mode: ExerciseMode(rawValue: $0.modeRaw), bilateral: $0.bilateral) }
    }

    /// Corrects custom exercises whose muscle is still the import's keyword guess (`CustomExerciseTraits.refined`):
    /// "Smith Machine JM Press" from chest to triceps, a hamstring curl from upper arms to hamstrings. Marked changed
    /// so the server gets them too. Safe to run at every launch: one it has corrected, or whose name says nothing
    /// more, is left alone. Returns how many changed.
    @discardableResult
    public func refineGuessedMuscles() throws -> Int {
        let records = try context.fetch(FetchDescriptor<CustomExerciseRecord>(predicate: #Predicate {
            $0.deletedAt == nil
        }))
        var changed = 0
        for record in records where ExerciseMode(rawValue: record.modeRaw) != .cardio {
            guard let better = CustomExerciseTraits.refined(name: record.name, bodyPart: record.bodyPart,
                                                            target: record.target) else { continue }
            record.bodyPart = better.bodyPart
            record.target = better.target
            record.updatedAt = now()
            record.dirty = true
            changed += 1
        }
        if changed > 0 { try context.save() }
        return changed
    }

    @discardableResult
    public func create(name: String, bodyPart: String, equipment: String, target: String, mode: ExerciseMode,
                       bilateral: Bool) throws -> Exercise {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let violation = DomainLimits.customExerciseNameViolation(trimmed) {
            throw GymDataError.invalidInput(violation)
        }
        let id = "custom-\(UUID().uuidString.lowercased())"
        context.insert(CustomExerciseRecord(id: id, name: trimmed, bodyPart: bodyPart, equipment: equipment,
                                            target: target, modeRaw: mode.rawValue, bilateral: bilateral, now: now()))
        try context.save()
        return Exercise(id: id, name: trimmed, bodyPart: bodyPart, equipment: equipment, target: target, isCustom: true,
                        mode: mode, bilateral: bilateral)
    }
}
