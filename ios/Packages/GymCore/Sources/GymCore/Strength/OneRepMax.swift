import Foundation

public enum OneRepMaxFormula: String, Codable, Sendable, CaseIterable {
    case epley, brzycki, lombardi
}

public enum OneRepMax {
    /// Estimates above this rep count are unreliable and are not reported.
    public static let maxReps = 12

    public static func estimate(weightKg: Double, reps: Int, formula: OneRepMaxFormula = .epley) -> Double? {
        guard weightKg > 0, (1...maxReps).contains(reps) else { return nil }
        if reps == 1 { return weightKg }
        let r = Double(reps)
        switch formula {
        case .epley: return weightKg * (1 + r / 30)
        case .brzycki: return weightKg * 36 / (37 - r)
        case .lombardi: return weightKg * pow(r, 0.10)
        }
    }

    /// Epley without the rep limit, for comparing the sets of one exercise (`HardSets.efforts`):
    /// weight × (1 + reps / 30).
    public static func epley(_ weightKg: Double, reps: Double) -> Double { weightKg * (1 + reps / 30) }

    /// The reps `weightKg` allows at `oneRepMax` (Epley inverted); negative when it's above it.
    public static func epleyReps(_ oneRepMax: Double, weight weightKg: Double) -> Double {
        30 * (oneRepMax / weightKg - 1)
    }
}
