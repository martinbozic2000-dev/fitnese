import Foundation

/// A set's place in its entry as the set table shows it (Motra): working sets are numbered 1, 2, 3 on their own;
/// warm-ups ("WU"), drop sets ("D") and cool-downs ("CD") carry their mark and don't take a number.
public enum SetOrdinal: Equatable, Sendable {
    case warmup(Int)
    case working(Int)
    case drop(Int)
    case cooldown(Int)

    /// 1-based working-set number, or nil for a warm-up, drop set or cool-down.
    public var workingPosition: Int? {
        if case .working(let n) = self { return n }
        return nil
    }

    /// What the set badge shows: "WU", "1", "D", "CD".
    public var badge: String {
        switch self {
        case .warmup: "WU"
        case .working(let n): String(n)
        case .drop: "D"
        case .cooldown: "CD"
        }
    }

    public var kind: SetKind {
        switch self {
        case .warmup: .warmup
        case .working: .working
        case .drop: .drop
        case .cooldown: .cooldown
        }
    }

    /// Each set's ordinal; every kind is counted on its own (the third working set is `.working(3)` however many
    /// warm-ups and drop sets come before it).
    public static func ordinals(for sets: [WorkoutSet]) -> [SetOrdinal] {
        var counts: [SetKind: Int] = [:]
        return sets.map { set in
            let kind = set.kind
            let n = (counts[kind] ?? 0) + 1
            counts[kind] = n
            switch kind {
            case .warmup: return .warmup(n)
            case .working: return .working(n)
            case .drop: return .drop(n)
            case .cooldown: return .cooldown(n)
            }
        }
    }
}

extension SetKind {
    /// Whether a rest comes before a set of this kind: warm-ups and drop sets follow the set before straight away
    /// (the table shows "–"); working sets and cool-downs get the exercise's rest.
    public var restsBefore: Bool {
        switch self {
        case .working, .cooldown: true
        case .warmup, .drop: false
        }
    }

    /// The set menu's titles.
    public var title: String {
        switch self {
        case .warmup: "Ogrevanje (WU)"
        case .working: "Delovna"
        case .drop: "Drop set"
        case .cooldown: "Ohlajanje (CD)"
        }
    }
}

/// The rest before a set, as the set table's Odmor column shows it and the rest timer runs it after the set before:
/// none before a warm-up or drop set (they follow straight away), the warm-up rest before the first set after the
/// warm-ups, else the exercise's rest.
public enum RestBefore: Equatable, Sendable {
    case noRest, afterWarmup, working

    /// The rest before `sets[index]`. The first set has the exercise's rest when it takes one (nothing comes before it
    /// in this exercise, but the table still shows the rest it will get).
    public static func of(_ sets: [WorkoutSet], at index: Int) -> RestBefore {
        guard sets.indices.contains(index), sets[index].kind.restsBefore else { return .noRest }
        return index > 0 && sets[index - 1].kind == .warmup ? .afterWarmup : .working
    }
}

extension WorkoutEntry {
    /// The rest to run once a set was logged: the one before the next set still to do; `.noRest` when the exercise is
    /// done or that set follows straight away (warm-up, drop set).
    public var restBeforeNextSet: RestBefore {
        guard let index = sets.firstIndex(where: { !$0.done }) else { return .noRest }
        return RestBefore.of(sets, at: index)
    }
}
