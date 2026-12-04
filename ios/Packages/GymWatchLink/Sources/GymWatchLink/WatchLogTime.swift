import Foundation

/// When a set logged on the watch was done. The phone used to stamp it when the command arrived, which is late by
/// however long the message took (seconds to minutes when the phone wasn't reachable and it was queued): the rest
/// timer started late and the set's stretch of the motion recording was off. The watch's own tap time is used
/// instead, when it is believable.
public enum WatchLogTime {
    /// A tap older than this is taken as arriving now (a command that sat in the queue for ages).
    public static let maxAge: TimeInterval = 15 * 60

    /// - Parameters:
    ///   - issuedAt: when the watch sent the command (its clock).
    ///   - now: when the phone applies it.
    ///   - notBefore: the latest thing known to have happened before it (the workout's start, the set logged last).
    public static func completionDate(issuedAt: Date, now: Date, notBefore: Date?) -> Date {
        guard issuedAt <= now, now.timeIntervalSince(issuedAt) <= maxAge else { return now }
        if let notBefore, issuedAt < notBefore { return now }
        return issuedAt
    }
}
