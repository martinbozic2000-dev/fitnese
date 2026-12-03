import Foundation

public enum RecoveryStatus: String, Sendable, Codable {
    case fresh, recovering, fatigued

    /// fresh ≥ 90 %, recovering 50–89 %, fatigued < 50 %.
    public init(percent: Int) {
        switch percent {
        case 90...: self = .fresh
        case 50..<90: self = .recovering
        default: self = .fatigued
        }
    }
}

public struct MuscleRecovery: Equatable, Sendable, Identifiable {
    public var id: MuscleGroup { group }
    public let group: MuscleGroup
    /// 0…100, 100 = fully recovered.
    public let percent: Int
    /// 0…1 remaining fatigue (`percent` before rounding, inverted).
    public let fatigue: Double
    /// When a hard set last worked this group (primary or secondary), nil if never in the given workouts.
    public let lastTrained: Date?
    /// When the remaining fatigue reaches zero, nil if already fully recovered.
    public let recoveredAt: Date?

    public var status: RecoveryStatus { RecoveryStatus(percent: percent) }

    public init(group: MuscleGroup, percent: Int, fatigue: Double, lastTrained: Date?, recoveredAt: Date?) {
        self.group = group
        self.percent = percent
        self.fatigue = fatigue
        self.lastTrained = lastTrained
        self.recoveredAt = recoveredAt
    }
}

/// Recovery per muscle group from recent workouts. Pure and deterministic (`now` is injected).
///
/// Per workout (at `endedAt ?? startedAt`) and group, `load` = Σ set effort × role weight (primary 1, secondary
/// 0.5; effort from each set's RIR, estimated from its weight when not logged: see `HardSets.efforts`). A session
/// leaves fatigue `0.9 × (1 − e^(−load / 4))` (more sets add less and less; one session never empties a muscle) that
/// fades as `(1 − t / T)²` (fast at first, slow at the end) over `T = clamp(24 + 8 × load, 24, 96) h × rate`, where
/// small, quick-recovering groups (arms, delts, traps, calves, abs) take 0.75 of the time and the big leg and
/// lower-back groups 1.25. Sessions combine as `1 − Π(1 − fatigue)`. Recovery % = round(100 × (1 − fatigue)).
/// Keep in sync with `server/src/shared/insights.ts` (shared fixture `fixtures/insights.json`).
public enum RecoveryModel {
    /// Fatigue a session leaves at most, and the load that leaves ~63 % of that.
    public static let maxSessionFatigue = 0.9
    public static let loadScale = 4.0
    public static let minHours = 24.0
    public static let hoursPerLoad = 8.0
    public static let maxHours = 96.0
    /// Workouts older than this can't leave fatigue (the longest recovery window).
    public static let lookback: TimeInterval = maxHours * 1.25 * 3_600

    /// Recovery time relative to a chest/back group.
    public static func rate(_ group: MuscleGroup) -> Double {
        switch group {
        case .biceps, .triceps, .forearms, .shoulders, .traps, .calves, .abs: 0.75
        case .quads, .hamstrings, .glutes, .lowerBack: 1.25
        case .chest, .upperBack, .lats, .adductors, .abductors: 1
        }
    }

    public static func recoveryHours(load: Double, group: MuscleGroup) -> Double {
        min(max(minHours + hoursPerLoad * load, minHours), maxHours) * rate(group)
    }

    /// Fatigue right after a session with `load` on a group, 0…`maxSessionFatigue`.
    public static func sessionFatigue(load: Double) -> Double {
        maxSessionFatigue * (1 - exp(-max(0, load) / loadScale))
    }

    /// What's left of `initial` fatigue `elapsedHours` into a recovery of `hours`.
    public static func remaining(_ initial: Double, elapsedHours: Double, hours: Double) -> Double {
        guard elapsedHours < hours else { return 0 }
        let left = 1 - max(0, elapsedHours) / hours
        return initial * left * left
    }

    /// Every `MuscleGroup` in declaration order. `workouts` should be finished workouts; ones after `now` are ignored.
    public static func compute(workouts: [Workout], exercise: (String) -> Exercise?, now: Date) -> [MuscleRecovery] {
        var freshness: [MuscleGroup: Double] = [:]
        var lastTrained: [MuscleGroup: Date] = [:]
        var recoveredAt: [MuscleGroup: Date] = [:]
        for workout in workouts {
            let at = workout.endedAt ?? workout.startedAt
            guard at <= now else { continue }
            let elapsedHours = now.timeIntervalSince(at) / 3_600
            for (group, load) in MuscleLoads.of(workout, exercise: exercise) {
                lastTrained[group] = max(lastTrained[group] ?? .distantPast, at)
                let hours = recoveryHours(load: load.load, group: group)
                let left = remaining(sessionFatigue(load: load.load), elapsedHours: elapsedHours, hours: hours)
                guard left > 0 else { continue }
                freshness[group, default: 1] *= 1 - left
                recoveredAt[group] = max(recoveredAt[group] ?? .distantPast, at.addingTimeInterval(hours * 3_600))
            }
        }
        return MuscleGroup.allCases.map { group in
            let f = min(1, max(0, 1 - (freshness[group] ?? 1)))
            let percent = Int((100 * (1 - f)).rounded())
            return MuscleRecovery(group: group, percent: percent, fatigue: f, lastTrained: lastTrained[group],
                                  recoveredAt: percent < 100 ? recoveredAt[group] : nil)
        }
    }

    /// Groups to suggest ("Fresh: back, biceps"): fresh, trained within `rotationDays` (so the list sticks to what
    /// the owner actually trains), not `limited`; most recovered first, then the longest since trained.
    public static func freshest(_ recoveries: [MuscleRecovery], limited: Set<MuscleGroup>, now: Date,
                                rotationDays: Int = 28, count: Int = 3) -> [MuscleGroup] {
        let since = now.addingTimeInterval(-Double(rotationDays) * 86_400)
        let order = Dictionary(uniqueKeysWithValues: MuscleGroup.allCases.enumerated().map { ($1, $0) })
        return recoveries
            .filter { r in
                guard let last = r.lastTrained else { return false }
                return r.status == .fresh && last >= since && !limited.contains(r.group)
            }
            .sorted { a, b in
                if a.percent != b.percent { return a.percent > b.percent }
                if a.lastTrained != b.lastTrained { return (a.lastTrained ?? .distantPast) < (b.lastTrained ?? .distantPast) }
                return order[a.group, default: 0] < order[b.group, default: 0]
            }
            .prefix(count)
            .map(\.group)
    }
}
