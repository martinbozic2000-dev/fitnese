import Foundation
import Testing
@testable import GymWatchLink

@Suite struct WatchFormatTests {
    @Test func weights() {
        #expect(WatchFormat.weight(135) == "135")
        #expect(WatchFormat.weight(62.5) == "62.5")
        #expect(WatchFormat.weight(134.922) == "134.9")
        #expect(WatchFormat.weight(134.99) == "135")
        #expect(WatchFormat.weight(0) == "0")
    }

    @Test func clocks() {
        #expect(WatchFormat.clock(5) == "0:05")
        #expect(WatchFormat.clock(90.9) == "1:30")
        #expect(WatchFormat.clock(3_723) == "1:02:03")
        #expect(WatchFormat.clock(-3) == "0:00")
        #expect(WatchFormat.countdown(0.2) == "0:01")
        #expect(WatchFormat.countdown(89.5) == "1:30")
    }

    /// Past its end the rest counts on ("+0:20"), it doesn't stay at "+0:00" (owner, 2026-12-06).
    @Test func restCountsOnPastItsEnd() {
        let end = Date(timeIntervalSinceReferenceDate: 1_000)
        #expect(WatchFormat.rest(endsAt: end, at: end.addingTimeInterval(-72)) == ("1:12", false))
        #expect(WatchFormat.rest(endsAt: end, at: end.addingTimeInterval(-0.3)) == ("0:01", false))
        #expect(WatchFormat.rest(endsAt: end, at: end) == ("+0:00", true))
        #expect(WatchFormat.rest(endsAt: end, at: end.addingTimeInterval(20.6)) == ("+0:20", true))
        #expect(WatchFormat.rest(endsAt: end, at: end.addingTimeInterval(95)) == ("+1:35", true))
    }
}
