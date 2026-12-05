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
/// Per workout (at `endedAt ?? startedAt`) and group, `load` = Σ set effort × how hard the movement works the group
/// (`HardSets.efforts`, `MuscleInvolvement`): effective hard sets, a set to failure counting 1.15. With
/// `x = load / 4` (four hard sets are a full session for a muscle) a session leaves
/// - lasting fatigue `0.95 × (1 − e^(−1.4x))` (0.72 after a full session; more sets add less and less) that fades as
///   `(1 − t / T)^1.5` over `T = clamp(48 × (0.4 + 0.6x), 20, 96) h × rate`: 48 h for a full session, 0.75 of that
///   for the small, quick groups (arms, delts, traps, calves, abs), 1.25 for the big leg groups and the lower back;
/// - and on top the session's own tiredness, 0.6 of that fatigue, halving every 3 hours, so a muscle reads low right
///   after its workout and most of the way back the next day.
/// Fatigues combine as `1 − Π(1 − fatigue)`. Recovery % = round(100 × (1 − fatigue)).
/// Anchors: sets to failure slow recovery up to 24–48 h while half the possible reps recover within 6–24 h
/// (Morán-Navarro et al. 2017); high volume costs more and longer than high intensity, up to 72 h in trained men
/// (Bartolomei et al. 2017).
/// Keep in sync with `server/src/shared/insights.ts` (shared fixture `fixtures/insights.json`).
public enum RecoveryModel {
    /// Effective hard sets that make a full session for a muscle.
    public static let fullSessionLoad = 4.0
    public static let maxSessionFatigue = 0.95
    public static let fatigueRate = 1.4
    /// Hours a full session takes to recover from, for a chest/back group.
    public static let fullSessionHours = 48.0
    public static let minHours = 20.0
    public static let maxHours = 96.0
    public static let fadePower = 1.5
    /// The session's own tiredness: this share of its lasting fatigue, halving every `acuteHalfLifeHours`.
    public static let acuteShare = 0.6
    public static let acuteHalfLifeHours = 3.0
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
        let x = max(0, load) / fullSessionLoad
        return min(max(fullSessionHours * (0.4 + 0.6 * x), minHours), maxHours) * rate(group)
    }

    /// Lasting fatigue right after a session with `load` on a group, 0…`maxSessionFatigue`.
    public static func sessionFatigue(load: Double) -> Double {
        maxSessionFatigue * (1 - exp(-fatigueRate * max(0, load) / fullSessionLoad))
    }

    /// What's left `elapsedHours` after a session that left `initial` lasting fatigue to fade over `hours`: the
    /// lasting part and the session's own tiredness, combined.
    public static func remaining(_ initial: Double, elapsedHours: Double, hours: Double) -> Double {
        let t = max(0, elapsedHours)
        guard t < hours else { return 0 }
        let lasting = initial * pow(1 - t / hours, fadePower)
        let acute = acuteShare * initial * pow(0.5, t / acuteHalfLifeHours)
        return 1 - (1 - lasting) * (1 - acute)
    }

    /// Every `MuscleGroup` in declaration order. `workouts` should be finished workouts; ones after `now` are ignored.
    /// `outside`: the workouts other apps recorded (football, runs, rides), as `OutsideMuscleLoad` costs them; they
    /// tire and recover the muscles the same way a session in the gym does.
    public static func compute(workouts: [Workout], exercise: (String) -> Exercise?, now: Date,
                               outside: [OutsideLoad] = []) -> [MuscleRecovery] {
        var freshness: [MuscleGroup: Double] = [:]
        var lastTrained: [MuscleGroup: Date] = [:]
        var recoveredAt: [MuscleGroup: Date] = [:]
        let sessions = workouts.map { workout in
            (at: workout.endedAt ?? workout.startedAt,
             loads: MuscleLoads.of(workout, exercise: exercise).mapValues(\.load))
        } + outside.map { (at: $0.at, loads: $0.loads) }
        for session in sessions {
            let at = session.at
            guard at <= now else { continue }
            let elapsedHours = now.timeIntervalSince(at) / 3_600
            for (group, load) in session.loads where load > 0 {
                lastTrained[group] = max(lastTrained[group] ?? .distantPast, at)
                let hours = recoveryHours(load: load, group: group)
                let left = remaining(sessionFatigue(load: load), elapsedHours: elapsedHours, hours: hours)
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
