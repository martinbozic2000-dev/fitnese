import Foundation
import GymCore

/// Pure edits of one exercise's planned sets for today (before the workout starts; see `TodayPlanEditor`). Every edit
/// keeps at least one working set and at most `maxWorkingSets` (the routine's limit), so a saved routine item stays
/// valid.
enum TodaySetEdits {
    /// Same bound as a routine item's `sets` (plan validation: 1–10).
    static let maxWorkingSets = 10
    static let maxWarmups = 5

    /// Working sets only: warm-ups, drop sets and cool-downs don't count toward the routine's sets.
    static func workingCount(_ sets: [WorkoutSet]) -> Int { sets.filter { $0.kind == .working }.count }

    /// One set replaced by `set` (e.g. `SetFieldFormat.applying`'s result for any field).
    static func replacing(_ sets: [WorkoutSet], index: Int, with set: WorkoutSet) -> [WorkoutSet] {
        replacing(sets, index: index) { _ in set }
    }

    /// Appends a copy of the last working set (or of the last set, as a working set, when there are only warm-ups).
    static func adding(to sets: [WorkoutSet]) -> [WorkoutSet] {
        guard workingCount(sets) < maxWorkingSets, let template = sets.last(where: { $0.kind == .working }) ?? sets.last
        else { return sets }
        return sets + [fresh(template, warmup: false).with(kind: .working)]
    }

    /// Removes one set unless it's the last working set.
    static func removing(from sets: [WorkoutSet], index: Int) -> [WorkoutSet] {
        guard sets.indices.contains(index), sets[index].kind != .working || workingCount(sets) > 1 else { return sets }
        return sets.enumerated().filter { $0.offset != index }.map(\.element)
    }

    /// Flips one set between warm-up and working, keeping at least one working set and the limits.
    static func togglingWarmup(_ sets: [WorkoutSet], index: Int) -> [WorkoutSet] {
        guard sets.indices.contains(index) else { return sets }
        return settingKind(sets, index: index, sets[index].warmup ? .working : .warmup)
    }

    /// Whether one set can become `kind`: at least one working set stays, at most `maxWorkingSets` working sets and
    /// `maxWarmups` warm-ups. Drop sets and cool-downs have no limit of their own (the workout's cap on sets holds).
    static func canSetKind(_ sets: [WorkoutSet], index: Int, _ kind: SetKind) -> Bool {
        guard sets.indices.contains(index) else { return false }
        let current = sets[index].kind
        guard current != kind else { return true }
        if current == .working, workingCount(sets) <= 1 { return false }
        switch kind {
        case .working: return workingCount(sets) < maxWorkingSets
        case .warmup: return sets.filter(\.warmup).count < maxWarmups
        case .drop, .cooldown: return true
        }
    }

    /// One set made `kind` (the set menu), within `canSetKind`'s limits; unchanged otherwise.
    static func settingKind(_ sets: [WorkoutSet], index: Int, _ kind: SetKind) -> [WorkoutSet] {
        guard canSetKind(sets, index: index, kind), sets[index].kind != kind else { return sets }
        return replacing(sets, index: index) { fresh($0, warmup: kind == .warmup, keepId: true).with(kind: kind) }
    }

    /// The routine item that plays back these sets: working set count, reps (or seconds) and the heaviest working
    /// weight with its pound number, stamped `now` so it overrides progression next time. Reps inside the item's range
    /// keep the range (today's target is usually its bottom, set by double progression); reps outside it move the top,
    /// and a range bottom above the new top is dropped.
    static func routineItem(_ item: RoutineExercise, from sets: [WorkoutSet], at now: Date) -> RoutineExercise {
        let working = sets.filter { $0.kind == .working }
        guard !working.isEmpty else { return item }
        let top = working.map(\.reps).max() ?? item.reps
        let bottom = working.map(\.reps).min() ?? top
        let withinRange = bottom >= (item.repsMin ?? item.reps) && top <= item.reps
        let reps = withinRange ? item.reps : top
        let sec = item.sec == nil ? nil : working.compactMap(\.sec).max() ?? item.sec
        let weight = heaviest(working)
        // The owner saved exactly this load — even when it equals the routine's old value or is zero (bodyweight) while
        // history has heavier sets: store and stamp it so the planned weight wins over progression next time.
        return RoutineExercise(id: item.id, exerciseId: item.exerciseId, sets: min(working.count, maxWorkingSets),
                               reps: reps, repsMin: item.repsMin.flatMap { $0 <= reps ? $0 : nil }, sec: sec,
                               weightKg: weight.kg, weightLb: weight.lb, mode: item.mode,
                               policy: item.policy, incKg: item.incKg, supersetGroup: item.supersetGroup,
                               weightSetAt: now)
    }

    /// The heaviest set's weight, preferring one with a pound number among sets of the same kg; 0 kg without sets.
    static func heaviest(_ sets: [WorkoutSet]) -> PoundWeight {
        let top = sets.map(\.weightKg).max() ?? 0
        let tied = sets.filter { $0.weightKg == top }
        return (tied.first { $0.weightLb != nil } ?? tied.first)?.weight ?? PoundWeight(kg: 0, lb: nil)
    }

    private static func replacing(_ sets: [WorkoutSet], index: Int,
                                  _ transform: (WorkoutSet) -> WorkoutSet) -> [WorkoutSet] {
        sets.enumerated().map { $0.offset == index ? transform($0.element) : $0.element }
    }

    /// A not-done copy of `set`, weight and pound number included.
    private static func fresh(_ set: WorkoutSet, warmup: Bool, keepId: Bool = false) -> WorkoutSet {
        WorkoutSet(id: keepId ? set.id : UUID(), weightKg: set.weightKg, weightLb: set.weightLb, reps: set.reps,
                   sec: set.sec, minutes: set.minutes, distanceM: set.distanceM, warmup: warmup,
                   multiplier: set.multiplier, style: set.style)
    }
}
