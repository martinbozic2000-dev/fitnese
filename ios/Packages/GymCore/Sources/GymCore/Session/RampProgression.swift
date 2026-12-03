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

    /// Reps the top set needs before the weight goes up: 10, or the top of a high-rep range (an exercise planned for
    /// 12–20 starts above 10, so 10 would add weight every time).
    public static func threshold(repsMin: Int?, reps: Int) -> Int {
        (repsMin ?? reps) >= repsToAddWeight ? max(reps, repsToAddWeight) : repsToAddWeight
    }

    /// One step: the next dumbbell or kettlebell (2 kg), else 5 kg (machines, cables, barbells).
    public static func incrementKg(equipment: String) -> Double {
        let lower = equipment.lowercased()
        return lower.contains("dumbbell") || lower.contains("kettlebell") ? 2 : 5
    }

    public struct Plan: Equatable, Sendable {
        public let sets: [WorkoutSet]
        /// The top set reached the threshold: every set is one step heavier.
        public let progressed: Bool
    }

    /// The next session from the `last` one's sets; nil when it had no working set. `progress` false keeps the weights
    /// (auto-progression off). Warm-ups are kept as they were.
    public static func next(last: [WorkoutSet], threshold: Int, incrementKg: Double, repsFloor: Int,
                            progress: Bool = true) -> Plan? {
        let working = last.filter { $0.kind == .working }
        guard let topKg = working.map(\.weightKg).max(),
              let top = working.last(where: { abs($0.weightKg - topKg) < 0.01 }) else { return nil }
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
}
