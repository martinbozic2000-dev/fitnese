import Foundation

/// What an outside workout (football, a run, a ride…) costs the muscles, in the recovery model's unit: effective hard
/// sets (`RecoveryModel`, four make a full session for a muscle). Owner, 2026-12-05: the recovery map should know he
/// played football for an hour, by how hard his heart worked.
///
/// `load = hours × perHour[group] × intensity`:
/// - `perHour`: hard sets' worth an hour of the sport at full effort costs each group it works (football: the legs,
///   most of all quads and hamstrings; a walk: almost nothing). Strength workouts from other apps, yoga, stretching and
///   golf cost none here (their muscles aren't known or they aren't hard on them).
/// - `intensity`: from the workout's average heart rate as a share of the heart rate reserve,
///   `r = (avg − 60) / (max − 60)`; `intensity = clamp((r − 0.3) / 0.5, 0.1, 1.2)`, so an average at 80 % of the
///   reserve is full effort and an easy one counts a tenth. `max` is the highest heart rate the owner reached in any
///   outside workout, at least 190. Without a heart rate a workout counts as `noHeartRateIntensity`.
public enum OutsideMuscleLoad {
    public static let restingHr = 60.0
    public static let minimumMaxHr = 190.0
    public static let noHeartRateIntensity = 0.4

    /// The owner's maximum heart rate as far as their outside workouts show it, at least `minimumMaxHr`.
    public static func maxHr(_ activities: [HealthActivity]) -> Double {
        max(minimumMaxHr, Double(activities.compactMap(\.maxHr).max() ?? 0))
    }

    /// 0.1…1.2: how hard the workout was, from its average heart rate (see the type).
    public static func intensity(avgHr: Int?, maxHr: Double) -> Double {
        guard let avgHr, maxHr > restingHr else { return noHeartRateIntensity }
        let reserve = (Double(avgHr) - restingHr) / (maxHr - restingHr)
        return min(max((reserve - 0.3) / 0.5, 0.1), 1.2)
    }

    /// Effective hard sets an hour of `kind` at full effort costs each group.
    public static func perHour(_ kind: OutsideWorkoutKind) -> [MuscleGroup: Double] {
        switch kind {
        case .soccer:
            [.quads: 4, .hamstrings: 4, .glutes: 3, .calves: 3, .adductors: 3, .abductors: 2, .abs: 1]
        case .running:
            [.quads: 3, .hamstrings: 2.5, .calves: 4, .glutes: 2]
        case .walking:
            [.calves: 1, .quads: 0.5, .glutes: 0.5]
        case .hiking:
            [.quads: 2, .glutes: 2, .calves: 2, .hamstrings: 1]
        case .cycling:
            [.quads: 4, .glutes: 2, .hamstrings: 1, .calves: 1.5]
        case .elliptical:
            [.quads: 2, .glutes: 1.5, .hamstrings: 1, .calves: 1]
        case .stairs:
            [.quads: 3, .glutes: 3, .calves: 2]
        case .rowing:
            [.lats: 2.5, .upperBack: 2.5, .quads: 2, .hamstrings: 1, .biceps: 1, .lowerBack: 1]
        case .swimming:
            [.lats: 3, .shoulders: 3, .triceps: 1.5, .chest: 1.5]
        case .tennis:
            [.quads: 2, .calves: 2, .shoulders: 2, .forearms: 1.5, .abs: 1]
        case .basketball:
            [.quads: 3, .calves: 3, .glutes: 2, .hamstrings: 2, .adductors: 1.5]
        case .boxing:
            [.shoulders: 2.5, .triceps: 1, .chest: 1, .abs: 1.5, .calves: 1]
        case .kickboxing, .martialArts:
            [.shoulders: 2, .quads: 1.5, .hamstrings: 1, .abs: 1.5, .calves: 1, .adductors: 1]
        case .climbing:
            [.forearms: 4, .lats: 3, .biceps: 2.5, .upperBack: 1.5]
        case .skiing:
            [.quads: 4, .glutes: 2, .adductors: 1.5]
        case .snowboarding:
            [.quads: 3, .glutes: 2, .calves: 1.5]
        case .jumpRope:
            [.calves: 4, .quads: 1, .shoulders: 1]
        case .dance:
            [.calves: 1.5, .quads: 1.5, .glutes: 1]
        case .hiit, .crossTraining, .mixedCardio, .functionalStrength:
            [.quads: 2, .glutes: 1.5, .shoulders: 1.5, .abs: 1, .calves: 1]
        case .core:
            [.abs: 3]
        case .traditionalStrength, .yoga, .pilates, .flexibility, .mindAndBody, .cooldown, .golf, .other:
            [:]
        }
    }

    /// The workout's cost to each group it works (only groups above zero).
    public static func loads(_ activity: HealthActivity, maxHr: Double) -> [MuscleGroup: Double] {
        let hours = max(0, activity.durationS) / 3_600
        let factor = hours * intensity(avgHr: activity.avgHr, maxHr: maxHr)
        guard factor > 0 else { return [:] }
        return perHour(OutsideWorkoutKind(slug: activity.kind)).compactMapValues { perHour in
            let load = perHour * factor
            return load > 0 ? load : nil
        }
    }

    /// The groups an outside workout worked hardest, most first (`limit` of them), for one line of text.
    public static func hardestGroups(_ activity: HealthActivity, maxHr: Double, limit: Int = 3) -> [MuscleGroup] {
        let order = Dictionary(uniqueKeysWithValues: MuscleGroup.allCases.enumerated().map { ($1, $0) })
        return loads(activity, maxHr: maxHr)
            .sorted { a, b in a.value != b.value ? a.value > b.value : order[a.key, default: 0] < order[b.key, default: 0] }
            .prefix(limit)
            .map(\.key)
    }

    /// The recovery model's input for these workouts (`RecoveryModel.compute`'s `outside`).
    public static func recoveryInputs(_ activities: [HealthActivity]) -> [OutsideLoad] {
        let maxHr = maxHr(activities)
        return activities.compactMap { activity in
            let loads = loads(activity, maxHr: maxHr)
            return loads.isEmpty ? nil : OutsideLoad(at: activity.endedAt, loads: loads)
        }
    }
}

/// An outside workout as the recovery model takes it: when it ended and what it cost each group.
public struct OutsideLoad: Sendable, Equatable {
    public let at: Date
    public let loads: [MuscleGroup: Double]

    public init(at: Date, loads: [MuscleGroup: Double]) {
        self.at = at
        self.loads = loads
    }
}
