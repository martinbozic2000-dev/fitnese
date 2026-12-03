import Foundation

/// Digital Crown stepping for the watch's Log set: in kg by 1 kg up to 20 kg and by 2.5 kg from there (owner,
/// 2026-12-03), in lb along the exercise's loadable grid (the phone's plate/dumbbell increment); reps by one.
public enum CrownStepper {
    public static let maxReps = 100
    /// Absorbs kg <-> lb float drift (134.9999999 lb is on the 135 lb grid point).
    private static let tolerance = 1e-6
    /// In kg: 1 kg steps below this weight, `kgHeavyStep` from it up (19, 20, 22.5, 25…).
    public static let kgSwitch = 20.0
    public static let kgLightStep = 1.0
    public static let kgHeavyStep = 2.5

    /// `weight` moved `steps` points. An off-grid weight (e.g. an imported 61.2 kg) first snaps to its neighbour in
    /// the crown's direction; zero steps keep it as is. Never below the grid's first point (or 0).
    public static func weight(_ weight: Double, steppedBy steps: Int, grid: WatchLoadGrid) -> Double {
        guard steps != 0 else { return weight }
        if grid.unit == .kg { return kgWeight(weight, steppedBy: steps) }
        guard grid.step > 0 else { return weight }
        let position = (weight - grid.offset) / grid.step
        let nearest = position.rounded()
        let onGrid = abs(position - nearest) < tolerance
        let base = onGrid ? nearest : (steps > 0 ? position.rounded(.down) : position.rounded(.up))
        let index = max(0, base + Double(steps))
        return max(0, grid.offset + index * grid.step)
    }

    /// The kg ladder: whole kilograms below `kgSwitch`, then `kgSwitch + k × kgHeavyStep`.
    static func kgWeight(_ weight: Double, steppedBy steps: Int) -> Double {
        var w = max(0, weight)
        for _ in 0..<abs(steps) {
            w = steps > 0 ? kgUp(w) : kgDown(w)
        }
        return w
    }

    private static func kgUp(_ w: Double) -> Double {
        if w < kgSwitch - tolerance { return min(kgSwitch, (w + tolerance).rounded(.down) + kgLightStep) }
        let k = ((w - kgSwitch) / kgHeavyStep + tolerance).rounded(.down)
        return kgSwitch + (k + 1) * kgHeavyStep
    }

    private static func kgDown(_ w: Double) -> Double {
        if w <= kgSwitch + tolerance { return max(0, (w - tolerance).rounded(.up) - kgLightStep) }
        let k = ((w - kgSwitch) / kgHeavyStep - tolerance).rounded(.up)
        return kgSwitch + (k - 1) * kgHeavyStep
    }

    public static func reps(_ reps: Int, steppedBy steps: Int) -> Int {
        min(max(0, reps + steps), maxReps)
    }
}

/// Command ids the phone already applied (persisted, newest last, bounded), so a command delivered twice — a
/// `sendMessage` whose reply was lost plus its `transferUserInfo` fallback — changes the workout once.
public struct WatchCommandLedger: Codable, Sendable, Equatable {
    public static let defaultCapacity = 200
    public let ids: [UUID]
    public let capacity: Int

    public init(capacity: Int = WatchCommandLedger.defaultCapacity) {
        self.init(ids: [], capacity: capacity)
    }

    private init(ids: [UUID], capacity: Int) {
        self.ids = ids
        self.capacity = max(1, capacity)
    }

    public func contains(_ id: UUID) -> Bool { ids.contains(id) }

    /// A copy that also remembers `id` (dropping the oldest beyond `capacity`).
    public func recording(_ id: UUID) -> WatchCommandLedger {
        guard !contains(id) else { return self }
        return WatchCommandLedger(ids: Array((ids + [id]).suffix(capacity)), capacity: capacity)
    }
}
