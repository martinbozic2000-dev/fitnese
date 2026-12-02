import Foundation
import Testing
@testable import GymRollins

/// The logging screen's watch icon: recording, waiting for the watch, or not recording.
@Suite struct WatchRecordingStatusTests {
    private func status(_ elapsed: TimeInterval, health: Bool = true, installed: Bool = true, claimed: Bool = false)
        -> WatchRecordingStatus {
        WatchRecordingStatus.of(elapsed: elapsed, healthEnabled: health, watchAppInstalled: installed,
                                claimedByWatch: claimed)
    }

    @Test func nothingWithoutAWatchAppOrHealth() {
        #expect(status(300, installed: false) == .notApplicable)
        #expect(status(300, health: false) == .notApplicable)
    }

    @Test func aClaimMeansTheWatchRecords() {
        #expect(status(5, claimed: true) == .recording)
        #expect(status(3_000, claimed: true) == .recording)
    }

    @Test func noClaimIsWaitingFirstThenNotRecording() {
        #expect(status(5) == .waiting)
        #expect(status(WatchRecordingStatus.grace) == .notRecording)
        #expect(status(600) == .notRecording)
    }
}
