import Foundation

// What the watch counted, set by set (owner, 2026-12-10): next to the reps the owner logged it shows where he
// corrected the count, and next to the planned reps whether a set was logged as it was offered. The phone keeps it
// only for the motion export (labels.json), where the rep counter is tuned on it.

/// What the watch told the phone about one set as it was logged (`WatchAction.repCount`).
public struct RepCountEntry: Codable, Sendable, Equatable {
    /// The reps the watch had counted (`RepCounter`); nil when it had counted none.
    public let counted: Int?
    /// The reps the set was planned with (what its card showed before anything was counted).
    public let planned: Int
    /// Logged with the watch's own Log set; false: the watch only saw the set get done (logged on the phone).
    public let onWatch: Bool
    public let at: Date

    public init(counted: Int?, planned: Int, onWatch: Bool, at: Date) {
        self.counted = counted
        self.planned = planned
        self.onWatch = onWatch
        self.at = at
    }
}

/// The entries by set, newest kept.
public struct RepCountLedger: Codable, Sendable, Equatable {
    /// About two years of the owner's training (some 80 sets a week).
    public static let limit = 8_000

    public private(set) var entries: [UUID: RepCountEntry]

    public init(entries: [UUID: RepCountEntry] = [:]) {
        self.entries = entries
    }

    public subscript(setId: UUID) -> RepCountEntry? { entries[setId] }

    /// Keeps `entry` for `setId` (a later one for the same set replaces it); past `limit` the oldest go.
    public mutating func record(_ entry: RepCountEntry, for setId: UUID, limit: Int = RepCountLedger.limit) {
        entries[setId] = entry
        let extra = entries.count - max(1, limit)
        guard extra > 0 else { return }
        // The oldest of the others go (the one just recorded stays, however old: a late delivery). Of equal times
        // by id, so the same ledger always drops the same ones.
        let oldest = entries.filter { $0.key != setId }.sorted {
            $0.value.at != $1.value.at ? $0.value.at < $1.value.at : $0.key.uuidString < $1.key.uuidString
        }
        for (id, _) in oldest.prefix(extra) { entries[id] = nil }
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> RepCountLedger {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RepCountLedger.self, from: data)
    }
}
