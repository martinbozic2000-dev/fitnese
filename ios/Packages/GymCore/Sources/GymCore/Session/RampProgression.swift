import Foundation

/// The owner's way of progressing (from his history): sets climb to a top set (70 / 75 / 80 kg), sometimes with a
/// lighter set after it, and once the top set reaches 10 reps every set goes up by one step next time (75 / 80 / 85).
/// Until then the weights stay and the reps are what to beat. The next session is built from the last one, so its
/// shape (how many sets, the steps between them, warm-ups, drop sets) is kept.
public enum RampProgression {
    /// Top-set reps that move the weight up.
    public static let repsToAddWeight = 10
    /// Reps dropped from each set when the weight goes up (heavier, so fewer), never below the range's bottom.
    public static let repsDropOnIncrease = 2

    /// Reps the top set needs before the weight goes up: 10 in a range that holds it (8–12), the top of a range that
    /// ends below it (5–8 moves at 8, which 10 would never let it reach), and the top of a high-rep range (an exercise
    /// planned for 12–20 starts above 10, so 10 would add weight every time).
    public static func threshold(repsMin: Int?, reps: Int) -> Int {
        (repsMin ?? reps) >= repsToAddWeight ? max(reps, repsToAddWeight) : min(reps, repsToAddWeight)
    }

    /// One step: the next dumbbell or kettlebell (2 kg), else 5 kg (machines, cables, barbells).
    public static func incrementKg(equipment: String) -> Double {
        let lower = equipment.lowercased()
        return lower.contains("dumbbell") || lower.contains("kettlebell") ? 2 : 5
    }

    /// One step for a routine's exercise: its own increment when one is set (a machine that only moves in 10 kg
    /// steps), else the equipment's.
    public static func incrementKg(own: Double?, equipment: String) -> Double {
        if let own, own > 0 { return own }
        return incrementKg(equipment: equipment)
    }

    public struct Plan: Equatable, Sendable {
        public let sets: [WorkoutSet]
        /// The top set reached the threshold: every set is one step heavier.
        public let progressed: Bool
    }

    /// The next session from the `last` one's sets; nil when it had no working set. `progress` false keeps the weights
    /// (auto-progression off). Warm-ups are kept as they were.
    ///
    /// The top set is the best one at the heaviest weight: with several sets there (45×10, 45×8) the first, fresh one
    /// decides and not the tired ones after it. Sets left undone don't count while any was done.
    public static func next(last: [WorkoutSet], threshold: Int, incrementKg: Double, repsFloor: Int,
                            progress: Bool = true) -> Plan? {
        guard let top = topSet(of: last) else { return nil }
        let up = progress && top.reps >= threshold
        let sets = last.map { set -> WorkoutSet in
            let raise = up && set.kind != .warmup
            let reps = raise ? max(repsFloor, set.reps - repsDropOnIncrease) : set.reps
            return WorkoutSet(weightKg: raise ? set.weightKg + incrementKg : set.weightKg,
                              weightLb: raise ? nil : set.weightLb, reps: reps, sec: set.sec, minutes: set.minutes,
                              distanceM: set.distanceM, warmup: set.warmup, multiplier: set.multiplier,
                              style: set.style)
        }
        return Plan(sets: sets, progressed: up)
    }

    /// The heaviest working weight of a session and the most reps done there; nil without a working set.
    public static func topSet(of sets: [WorkoutSet]) -> (weightKg: Double, reps: Int)? {
        let working = sets.filter { $0.kind == .working }
        let judged = working.contains(where: \.done) ? working.filter(\.done) : working
        guard let topKg = judged.map(\.weightKg).max() else { return nil }
        let reps = judged.filter { abs($0.weightKg - topKg) < 0.01 }.map(\.reps).max() ?? 0
        return (weightKg: topKg, reps: reps)
    }

    /// The next sets of a routine's reps exercise from its `last` session, or nil to plan from the routine instead: no
    /// last session, not a reps exercise, a weight fixed for today, or a routine weight set after that session to
    /// another weight than its top set's (a planned weight wins in either direction). The same weight set again is no
    /// new plan: the last session still decides, so its shape and its earned step are kept.
    public static func nextSets(item: RoutineExercise, policy: ProgressionPolicy, equipment: String,
                                last: (date: Date, entry: WorkoutEntry)?) -> [WorkoutSet]? {
        guard let last, item.mode == .reps, item.fixedWeightKg == nil else { return nil }
        if let setAt = item.weightSetAt, setAt > last.date, plansAnotherWeight(item, than: last.entry.sets) {
            return nil
        }
        return next(last: last.entry.sets, threshold: threshold(repsMin: item.repsMin, reps: item.reps),
                    incrementKg: incrementKg(own: item.incKg, equipment: equipment),
                    repsFloor: item.repsMin ?? max(1, item.reps - 4), progress: policy != .off)?.sets
    }

    private static func plansAnotherWeight(_ item: RoutineExercise, than sets: [WorkoutSet]) -> Bool {
        guard let planned = item.weightKg, let top = topSet(of: sets) else { return true }
        return abs(planned - top.weightKg) > 0.01
    }
}
