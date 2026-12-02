import Foundation
import WatchConnectivity

/// Whether the Apple Watch is recording the running workout (its HealthKit session, which puts the workout with heart
/// rate and calories into Apple Fitness and from there to Strava). Pure, for testing; the logging screen shows it.
enum WatchRecordingStatus: Equatable {
    /// No watch with Fitnese on it, or Apple Health is off in Fitnese: nothing to show.
    case notApplicable
    /// Just started: the watch hasn't answered yet.
    case waiting
    /// The watch claimed the workout: it records it and writes it to Health.
    case recording
    /// No claim after `grace`: the watch isn't recording (its app was never opened, or Health access was refused).
    case notRecording

    /// How long a new workout waits for the watch before it counts as not recording.
    static let grace: TimeInterval = 20

    static func of(elapsed: TimeInterval, healthEnabled: Bool, watchAppInstalled: Bool, claimedByWatch: Bool)
        -> WatchRecordingStatus {
        guard healthEnabled, watchAppInstalled else { return .notApplicable }
        if claimedByWatch { return .recording }
        return elapsed < grace ? .waiting : .notRecording
    }
}

/// The paired watch has Fitnese installed (WatchConnectivity's view; false until the session is activated).
enum WatchPresence {
    static var appInstalled: Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        return session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
    }
}
