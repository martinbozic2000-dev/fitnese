import Foundation

/// The rest the owner actually took before a done set, and the rest they usually take on an exercise.
///
/// A set is logged (✓) when it ends, so the time between two ✓ holds the rest and the later set itself. The set's
/// length is estimated (`setSeconds`) and taken off: what is left is the rest. Sets logged together (Log All Sets, or
/// logged afterwards) leave no rest to measure, and a gap past `DomainLimits.restSec`'s top is a forgotten ✓, not a
/// rest: both give nil.
public enum ActualRest {
    /// Seconds per rep for the set-length estimate (a controlled rep, both ways).
    public static let secondsPerRep: TimeInterval = 3
    /// What is left of a gap after the set's length must be at least this to count as a rest.
    public static let minimumSec: TimeInterval = 5
    /// The usual rest looks at this many of the exercise's latest workouts...
    public static let sessionCount = 5
    /// ...and needs at least this many measured rests from them.
    public static let minimumSamples = 4
    /// The usual rest is rounded to this step.
    public static let stepSec = 5
    /// The usual rest is never shorter than the rest picker's first row.
    public static let floorSec = 30

    /// The estimated length of a done set: reps × `secondsPerRep`, a timed set's seconds, a cardio set's minutes.
    public static func setSeconds(_ set: WorkoutSet, mode: ExerciseMode) -> TimeInterval {
        switch mode {
        case .reps: TimeInterval(max(0, set.reps)) * secondsPerRep
        case .time: TimeInterval(max(0, set.sec ?? 0))
        case .cardio: max(0, set.minutes ?? 0) * 60
        }
    }

    /// The rest taken before `sets[index]`, in whole seconds: the gap since the set before it was logged, less this
    /// set's length. Nil when the set takes no rest (a warm-up or drop set, or the first set), when either set isn't
    /// done with a log time, or when the gap isn't a rest (see the type).
    public static func before(_ sets: [WorkoutSet], at index: Int, mode: ExerciseMode) -> Int? {
        guard index > 0, sets.indices.contains(index), RestBefore.of(sets, at: index) != .noRest else { return nil }
        let set = sets[index]
        let previous = sets[index - 1]
        guard set.done, previous.done, let end = set.completedAt, let start = previous.completedAt else { return nil }
        let rest = end.timeIntervalSince(start) - setSeconds(set, mode: mode)
        guard rest >= minimumSec, rest <= TimeInterval(DomainLimits.restSec.upperBound) else { return nil }
        return Int(rest.rounded(.down))
    }

    /// The rests between working sets of one entry (not the rest after the warm-ups), in order. A superset's entry
    /// gives none: its gaps hold the other exercise's sets too.
    public static func workingRests(of entry: WorkoutEntry, mode: ExerciseMode) -> [Int] {
        guard entry.supersetGroup == nil else { return [] }
        return entry.sets.indices.compactMap { index in
            RestBefore.of(entry.sets, at: index) == .working ? before(entry.sets, at: index, mode: mode) : nil
        }
    }

    /// The rest the owner usually takes between working sets of an exercise: the median of the measured rests in its
    /// latest `sessionCount` workouts (`entries`, newest first), rounded to `stepSec`, at least `floorSec`. Nil with
    /// fewer than `minimumSamples` measured rests.
    public static func usual(entries: [WorkoutEntry], mode: ExerciseMode) -> Int? {
        let rests = entries.prefix(sessionCount).flatMap { workingRests(of: $0, mode: mode) }.sorted()
        guard rests.count >= minimumSamples else { return nil }
        let middle = rests.count / 2
        let median = rests.count.isMultiple(of: 2)
            ? Double(rests[middle - 1] + rests[middle]) / 2 : Double(rests[middle])
        let rounded = Int((median / Double(stepSec)).rounded()) * stepSec
        return min(max(rounded, floorSec), DomainLimits.restSec.upperBound)
    }
}
