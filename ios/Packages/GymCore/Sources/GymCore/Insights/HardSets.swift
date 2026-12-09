import Foundation

/// Which logged sets count as "hard sets" for recovery and weekly targets, and how hard they were.
public enum HardSets {
    /// Done, not a warm-up, and with some work in it (reps, or time for timed sets). Weight may be 0 (bodyweight).
    public static func isHard(_ set: WorkoutSet) -> Bool {
        guard set.done, !set.warmup else { return false }
        return set.reps > 0 || (set.sec ?? 0) > 0 || (set.minutes ?? 0) > 0
    }

    /// Effort multiplier from reps in reserve (logged RIR, else 10 − RPE); nil when neither was logged.
    public static func loggedRIR(_ set: WorkoutSet) -> Double? {
        set.rir ?? set.rpe.map { 10 - $0 }
    }

    /// Effort multiplier from a logged RIR/RPE; 1 when neither was logged (a plain set counts as hard).
    public static func effort(_ set: WorkoutSet) -> Double {
        effort(rir: loggedRIR(set) ?? assumedTopSetRIR)
    }

    /// How much a set at `rir` reps in reserve tires (and trains) its muscles. Sets near failure count fully; far
    /// from it they count little (Refalo et al. 2023, Robinson et al. 2024: stimulus and fatigue fall off past
    /// ~5 RIR), and a set to failure costs more than one a rep short of it (Morán-Navarro et al. 2017: failure
    /// considerably lengthens recovery). Fractions round down to the harder band.
    /// RIR 0 → 1.15, 1 → 1.0, 2 → 0.9, 3 → 0.75, 4 → 0.6, 5 → 0.5, 6–7 → 0.35, 8–9 → 0.2, 10+ → 0.1.
    public static func effort(rir: Double) -> Double {
        switch max(0, rir).rounded(.down) {
        case ..<1: return failureEffort
        case 1: return 1
        case 2: return 0.9
        case 3: return 0.75
        case 4: return 0.6
        case 5: return 0.5
        case 6, 7: return 0.35
        case 8, 9: return 0.2
        default: return 0.1
        }
    }

    /// A set to failure, against 1 for a set one rep short of it.
    public static let failureEffort = 1.15
    /// RIR a set without one is taken to have had at the exercise's top weight (owner, 2026-12-03: nearly every set
    /// goes to failure, the ones at one weight all of them).
    public static let assumedTopSetRIR = 0.0
    /// With no RIR logged for the exercise, every set within this share of its heaviest weight is such a top set:
    /// repeating a weight loses reps to fatigue (25×16, 12, 10), not to holding back.
    public static let topWeightShare = 0.975
    /// Sets within this share of the heaviest weight are working sets: their estimated RIR is at most
    /// `workingSetMaxRIR` (or the lowest RIR the owner logged for the exercise, when that is more).
    public static let workingSetShare = 0.9
    public static let workingSetMaxRIR = 1.0

    /// How much of the reps a set could have had it did (`reps / (reps + RIR)`), as effort: fatigue follows the share
    /// of the possible reps done, not only the reps left (Morán-Navarro et al. 2017: half the possible reps recover
    /// far sooner than sets to failure, at any load). 85 %+ → 1, 75 % → 0.9, 65 % → 0.75, 55 % → 0.6, 45 % → 0.5,
    /// 35 % → 0.35, 25 % → 0.2, less → 0.1.
    public static func effort(share: Double) -> Double {
        switch share {
        case 0.85...: return 1
        case 0.75...: return 0.9
        case 0.65...: return 0.75
        case 0.55...: return 0.6
        case 0.45...: return 0.5
        case 0.35...: return 0.35
        case 0.25...: return 0.2
        default: return 0.1
        }
    }

    /// Effort of each of an exercise's sets (same order as `sets`, which should be its hard sets). Most sets carry no
    /// RIR (often only the last one does), so a set without one is judged against the exercise's strength that
    /// session: an Epley 1RM from its logged sets (reps + RIR), and at least from every set's own reps (it can't be
    /// stronger than what was done), else from the best set at `assumedTopSetRIR`. Its RIR is then the reps that
    /// weight allows minus the reps done (`assumedTopSetRIR` at the top weight, at most `workingSetMaxRIR` near it),
    /// and it counts by that or by the share of the possible reps done, whichever is harder, so ramp-up sets (60×11,
    /// 80×9 before 100×8, which can't have been near failure) count in part. A drop set without RIR is taken to
    /// failure. Unweighted or timed sets keep `effort(_:)`.
    public static func efforts(_ sets: [WorkoutSet]) -> [Double] {
        let weighted = sets.filter { $0.weightKg > 0 && $0.reps > 0 }
        let logged = weighted.compactMap { set in
            loggedRIR(set).map { OneRepMax.epley(set.weightKg, reps: Double(set.reps) + max(0, $0)) }
        }
        let done = weighted.map { OneRepMax.epley($0.weightKg, reps: Double($0.reps)) }
        let capacity: Double? = logged.isEmpty
            ? weighted.map { OneRepMax.epley($0.weightKg, reps: Double($0.reps) + assumedTopSetRIR) }.max()
            : max(logged.max() ?? 0, done.max() ?? 0)
        let heaviest = weighted.map(\.weightKg).max() ?? 0
        let lowestLogged = weighted.compactMap(loggedRIR).min()
        let workingCap = max(workingSetMaxRIR, lowestLogged ?? 0)
        return sets.map { set in
            if let rir = loggedRIR(set) { return effort(rir: rir) }
            if set.style == .drop { return failureEffort }
            guard let capacity, set.weightKg > 0, set.reps > 0 else { return effort(set) }
            var rir = max(0, OneRepMax.epleyReps(capacity, weight: set.weightKg) - Double(set.reps))
            if set.weightKg >= workingSetShare * heaviest { rir = min(rir, workingCap) }
            if lowestLogged == nil, set.weightKg >= topWeightShare * heaviest { rir = min(rir, assumedTopSetRIR) }
            // An estimated set counts by the harder reading: its reps left, or its share of the possible reps
            // (80×9 when 19 were possible is half a set's effort, not a tenth).
            return max(effort(rir: rir), effort(share: Double(set.reps) / (Double(set.reps) + rir)))
        }
    }
}

/// Per-group work in one workout: `sets` = hard sets weighted by role (prime mover 1, synergist 0.5, helpers
/// nothing; `MuscleInvolvement.setShares`) for weekly counts; `load` = each set's effort (`HardSets.efforts`)
/// weighted by how hard the movement works the group (`MuscleInvolvement`), for recovery.
public enum MuscleLoads {
    public struct Load: Equatable, Sendable {
        public var sets: Double
        public var load: Double

        public init(sets: Double, load: Double) {
            self.sets = sets
            self.load = load
        }
    }

    public static func of(_ workout: Workout, exercise: (String) -> Exercise?) -> [MuscleGroup: Load] {
        var out: [MuscleGroup: Load] = [:]
        for entry in workout.entries {
            guard let ex = exercise(entry.exerciseId) else { continue }
            let hard = entry.sets.filter(HardSets.isHard)
            guard !hard.isEmpty else { continue }
            let count = Double(hard.count)
            for c in MuscleInvolvement.setShares(ex) {
                out[c.group, default: Load(sets: 0, load: 0)].sets += count * c.weight
            }
            let effort = HardSets.efforts(hard).reduce(0, +)
            for c in MuscleInvolvement.of(ex) {
                out[c.group, default: Load(sets: 0, load: 0)].load += effort * c.weight
            }
        }
        return out
    }
}
