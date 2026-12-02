import Testing
@testable import GymRollins

/// Slovenian count forms on a saved workout's detail ("6 vaj · 18 serij").
@Suite struct RoutineDetailTextTests {
    @Test func countFormsFollowTheLastTwoDigits() {
        let vaj = { (n: Int) in RoutineDetailView.count(n, "vaja", "vaji", "vaje", "vaj") }
        #expect(vaj(1) == "1 vaja")
        #expect(vaj(2) == "2 vaji")
        #expect(vaj(3) == "3 vaje" && vaj(4) == "4 vaje")
        #expect(vaj(5) == "5 vaj" && vaj(11) == "11 vaj" && vaj(0) == "0 vaj")
        #expect(vaj(101) == "101 vaja" && vaj(102) == "102 vaji")
    }
}
