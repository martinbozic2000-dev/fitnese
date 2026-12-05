import Foundation
import Testing
@testable import GymCore

@Suite struct OutsideMuscleLoadTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func activity(_ kind: String, minutes: Double, avgHr: Int?, maxHr: Int? = nil,
                          endingHoursBefore hours: Double = 0) -> HealthActivity {
        let end = t0.addingTimeInterval(-hours * 3_600)
        return HealthActivity(id: UUID(), kind: kind, startedAt: end.addingTimeInterval(-minutes * 60), endedAt: end,
                              durationS: minutes * 60, avgHr: avgHr, maxHr: maxHr, sourceName: "Apple Watch",
                              fromWatch: true)
    }

    @Test func intensityFollowsTheHeartRateReserve() {
        // Reserve 130 bpm (60 → 190).
        #expect(abs(OutsideMuscleLoad.intensity(avgHr: 164, maxHr: 190) - 1.0) < 1e-9, "80 % of the reserve")
        #expect(abs(OutsideMuscleLoad.intensity(avgHr: 130, maxHr: 190) - (70.0 / 130 - 0.3) / 0.5) < 1e-9)
        #expect(OutsideMuscleLoad.intensity(avgHr: 80, maxHr: 190) == 0.1, "an easy walk: the floor")
        #expect(OutsideMuscleLoad.intensity(avgHr: 189, maxHr: 190) == 1.2, "the ceiling")
        #expect(OutsideMuscleLoad.intensity(avgHr: nil, maxHr: 190) == OutsideMuscleLoad.noHeartRateIntensity)
    }

    @Test func theMaxHeartRateIsTheHighestSeenButAtLeast190() {
        #expect(OutsideMuscleLoad.maxHr([activity("soccer", minutes: 50, avgHr: 130, maxHr: 175)]) == 190)
        #expect(OutsideMuscleLoad.maxHr([activity("running", minutes: 30, avgHr: 170, maxHr: 198)]) == 198)
        #expect(OutsideMuscleLoad.maxHr([]) == 190)
    }

    @Test func anHourOfFootballLoadsTheLegsAndALittleAbs() {
        let football = activity("soccer", minutes: 53, avgHr: 130, maxHr: 175)
        let loads = OutsideMuscleLoad.loads(football, maxHr: 190)
        let factor = 53.0 / 60 * OutsideMuscleLoad.intensity(avgHr: 130, maxHr: 190)
        #expect(abs((loads[.quads] ?? 0) - 4 * factor) < 1e-9)
        #expect(abs((loads[.abs] ?? 0) - factor) < 1e-9)
        #expect(loads[.chest] == nil && loads[.biceps] == nil)
        #expect(OutsideMuscleLoad.hardestGroups(football, maxHr: 190) == [.quads, .hamstrings, .glutes])
    }

    @Test func workoutsWithUnknownMusclesCostNothing() {
        for kind in ["traditional_strength", "yoga", "golf", "something_new"] {
            #expect(OutsideMuscleLoad.loads(activity(kind, minutes: 60, avgHr: 150), maxHr: 190).isEmpty)
        }
        #expect(OutsideMuscleLoad.recoveryInputs([activity("yoga", minutes: 60, avgHr: 100)]).isEmpty)
    }

    @Test func footballTiresTheLegsOnTheRecoveryMapAndTheyRecover() {
        let football = activity("soccer", minutes: 53, avgHr: 130, maxHr: 175, endingHoursBefore: 5)
        let inputs = OutsideMuscleLoad.recoveryInputs([football])
        let now = t0
        let recovery = RecoveryModel.compute(workouts: [], exercise: { _ in nil }, now: now, outside: inputs)
        let quads = recovery.first { $0.group == .quads }!
        #expect(quads.status == .recovering)
        #expect(quads.lastTrained == football.endedAt)
        #expect(recovery.first { $0.group == .chest }!.percent == 100)
        let later = RecoveryModel.compute(workouts: [], exercise: { _ in nil }, now: now.addingTimeInterval(3 * 86_400),
                                          outside: inputs)
        #expect(later.first { $0.group == .quads }!.percent == 100)
    }

    @Test func noOutsideWorkoutsLeavesTheRecoveryAsItWas() {
        let empty = RecoveryModel.compute(workouts: [], exercise: { _ in nil }, now: t0)
        #expect(empty.allSatisfy { $0.percent == 100 })
    }
}
