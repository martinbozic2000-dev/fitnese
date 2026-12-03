import Foundation
import Testing
@testable import GymCore

struct RecoveryModelTests {
    typealias F = InsightsFixture
    let now = F.date("2026-09-26T09:00:00Z")

    private func recovery(_ workouts: [Workout]) -> [MuscleGroup: MuscleRecovery] {
        Dictionary(uniqueKeysWithValues: RecoveryModel.compute(workouts: workouts, exercise: F.lookup, now: now)
            .map { ($0.group, $0) })
    }

    @Test func noHistoryIsFullyFresh() {
        let all = RecoveryModel.compute(workouts: [], exercise: F.lookup, now: now)
        #expect(all.map(\.group) == MuscleGroup.allCases)
        #expect(all.allSatisfy { $0.percent == 100 && $0.status == .fresh && $0.lastTrained == nil && $0.recoveredAt == nil })
    }

    /// A set without RIR at the exercise's top weight is taken to failure.
    private let f = HardSets.failureEffort

    /// Recovery % `hours` after one session with `load` on `group`.
    private func expected(load: Double, group: MuscleGroup, after hours: Double) -> Int {
        let left = RecoveryModel.remaining(RecoveryModel.sessionFatigue(load: load), elapsedHours: hours,
                                           hours: RecoveryModel.recoveryHours(load: load, group: group))
        return Int((100 * (1 - left)).rounded())
    }

    @Test func recoveryHoursScaleWithLoadAndGroupSize() {
        #expect(RecoveryModel.recoveryHours(load: 4, group: .chest) == 48) // a full session
        #expect(abs(RecoveryModel.recoveryHours(load: 2, group: .chest) - 33.6) < 1e-9)
        #expect(RecoveryModel.recoveryHours(load: 0, group: .chest) == 20)
        #expect(RecoveryModel.recoveryHours(load: 20, group: .chest) == 96)
        #expect(RecoveryModel.recoveryHours(load: 4, group: .biceps) == 36) // small groups: 0.75
        #expect(RecoveryModel.recoveryHours(load: 4, group: .quads) == 60) // big leg groups: 1.25
        #expect(RecoveryModel.recoveryHours(load: 20, group: .hamstrings) == 120)
    }

    @Test func moreSetsAddLessAndOneSessionNeverEmptiesAMuscle() {
        let two = RecoveryModel.sessionFatigue(load: 2), four = RecoveryModel.sessionFatigue(load: 4)
        #expect(abs(four - 0.95 * (1 - exp(-1.4))) < 1e-12) // 0.716 after a full session
        #expect(four > two && four - two < two)
        #expect(RecoveryModel.sessionFatigue(load: 100) <= 0.95)
        #expect(RecoveryModel.sessionFatigue(load: 0) == 0)
    }

    @Test func aMuscleReadsLowRightAfterAndMostOfTheWayBackTheNextDay() {
        let f = RecoveryModel.sessionFatigue(load: 4)
        // Right after: the lasting fatigue and the session's own tiredness (0.6 of it) together.
        #expect(abs(RecoveryModel.remaining(f, elapsedHours: 0, hours: 48) - (1 - (1 - f) * (1 - 0.6 * f))) < 1e-12)
        #expect(expected(load: 4, group: .chest, after: 0) == 16)
        #expect(expected(load: 4, group: .chest, after: 12) == 52)
        #expect(expected(load: 4, group: .chest, after: 24) == 75)
        #expect(expected(load: 4, group: .chest, after: 36) == 91)
        #expect(expected(load: 4, group: .chest, after: 48) == 100)
        // The session's own tiredness halves every 3 hours.
        let at3 = RecoveryModel.remaining(f, elapsedHours: 3, hours: 48)
        #expect(abs(at3 - (1 - (1 - f * pow(1 - 3.0 / 48, 1.5)) * (1 - 0.3 * f))) < 1e-12)
        #expect(RecoveryModel.remaining(f, elapsedHours: 60, hours: 48) == 0)
    }

    @Test func singleSession() {
        // 3 sets of bench to failure ended 24 h ago: chest load 3.45 over 44 h; triceps and shoulders half of it.
        let w = F.workout("2026-09-25T08:00:00Z", [("0025", F.sets(3))])
        let r = recovery([w])
        let chest = r[.chest]!
        #expect(chest.percent == expected(load: 3 * f, group: .chest, after: 24))
        #expect(chest.percent == 79)
        #expect(chest.status == .recovering)
        #expect(chest.lastTrained == F.date("2026-09-25T09:00:00Z"))
        let done = F.date("2026-09-25T09:00:00Z").addingTimeInterval(48 * (0.4 + 0.6 * 3 * f / 4) * 3_600)
        #expect(abs(chest.recoveredAt!.timeIntervalSince(done)) < 1)
        #expect(r[.triceps]!.percent == expected(load: 1.5 * f, group: .triceps, after: 24))
        #expect(r[.triceps]!.percent >= 97)
        #expect(r[.triceps]!.lastTrained == F.date("2026-09-25T09:00:00Z"))
        #expect(r[.biceps]!.percent == 100)
    }

    @Test func rightAfterAHeavySessionTheMuscleIsNearlySpent() {
        let w = F.workout("2026-09-26T07:00:00Z", [("0025", F.sets(12))]) // ended 1 h ago
        let chest = recovery([w])[.chest]!
        #expect(chest.percent == expected(load: 12 * f, group: .chest, after: 1))
        #expect(chest.percent < 10)
        #expect(chest.status == .fatigued)
        #expect(chest.recoveredAt == F.date("2026-09-26T08:00:00Z").addingTimeInterval(96 * 3_600))
    }

    @Test func fullyRecoveredAfterTheWindow() {
        let w = F.workout("2026-09-22T08:00:00Z", [("0025", F.sets(4))]) // 4 sets → 48 h, ended 96 h ago
        let chest = recovery([w])[.chest]!
        #expect(chest.percent == 100)
        #expect(chest.recoveredAt == nil)
        #expect(chest.lastTrained == F.date("2026-09-22T09:00:00Z"))
    }

    @Test func sessionsCombineWithoutGoingPastEmpty() {
        let a = F.workout("2026-09-25T08:00:00Z", [("0025", F.sets(3))])
        let b = F.workout("2026-09-26T07:00:00Z", [("0662", F.sets(3, kg: 0, reps: 20))]) // push-ups, 1 h ago
        let chest = recovery([a, b])[.chest]!
        let left = (1 - Double(expected(load: 3 * f, group: .chest, after: 24)) / 100)
        let fresh = (1 - Double(expected(load: 3 * f, group: .chest, after: 1)) / 100)
        #expect(abs(chest.percent - Int((100 * (1 - left) * (1 - fresh)).rounded())) <= 1)
        #expect(chest.percent < expected(load: 3 * f, group: .chest, after: 1))
        #expect(chest.lastTrained == F.date("2026-09-26T08:00:00Z"))
        let many = (0..<4).map { _ in F.workout("2026-09-26T07:00:00Z", [("0025", F.sets(6))]) }
        let tired = recovery(many)[.chest]!.percent
        #expect(tired >= 0 && tired < 3)
    }

    @Test func bodyweightSetsLoadLikeAnyOther() {
        let w = F.workout("2026-09-25T08:00:00Z", [("0662", F.sets(3, kg: 0, reps: 20))])
        #expect(recovery([w])[.chest]!.percent == 79)
    }

    @Test func cardioWarmupsAndFutureWorkoutsDontFatigue() {
        let cardio = F.workout("2026-09-26T07:00:00Z", [("run", F.sets(1, reps: 1, sec: 1_800))])
        let warm = F.workout("2026-09-26T07:00:00Z", [("0025", F.sets(4, warmup: true))])
        let future = F.workout("2026-09-27T07:00:00Z", [("0025", F.sets(4))])
        let r = recovery([cardio, warm, future])
        #expect(r.values.allSatisfy { $0.percent == 100 && $0.lastTrained == nil })
    }

    @Test func lowEffortSetsFatigueLess() {
        let hard = F.workout("2026-09-26T07:00:00Z", [("0025", F.sets(3, rir: 0))])
        let easy = F.workout("2026-09-26T07:00:00Z", [("0025", F.sets(3, rir: 5))])
        #expect(recovery([easy])[.chest]!.percent > recovery([hard])[.chest]!.percent)
    }

    @Test func rampUpSetsBeforeTheTopSetCountInPart() {
        // The owner's style: 60×11, 80×9, then 100×8 at RIR 1: 1.7 hard sets, not 3 and not 1.
        let ramp = F.workout("2026-09-26T01:00:00Z", [("0025", [
            WorkoutSet(weightKg: 60, reps: 11, done: true), WorkoutSet(weightKg: 80, reps: 9, done: true),
            WorkoutSet(weightKg: 100, reps: 8, done: true, rir: 1),
        ])])
        let three = F.workout("2026-09-26T01:00:00Z", [("0025", F.sets(3, kg: 100, reps: 8, rir: 1))])
        let one = F.workout("2026-09-26T01:00:00Z", [("0025", F.sets(1, kg: 100, reps: 8, rir: 1))])
        let rampChest = recovery([ramp])[.chest]!.percent
        #expect(rampChest == expected(load: 1.7, group: .chest, after: 7))
        #expect(rampChest > recovery([three])[.chest]!.percent)
        #expect(rampChest < recovery([one])[.chest]!.percent)
    }

    @Test func musclesThatOnlyHelpedRecoverSoonerThanTheOnesTrained() {
        // Bench and pull-downs 12 h ago: chest and lats are mid-recovery, the arms that helped well ahead.
        let w = F.workout("2026-09-25T20:00:00Z", [("0025", F.sets(4)), ("0198", F.sets(4))])
        let r = recovery([w])
        #expect(r[.chest]!.percent == expected(load: 4 * f, group: .chest, after: 12))
        #expect(r[.lats]!.percent == expected(load: 4 * f, group: .lats, after: 12))
        #expect(r[.triceps]!.percent == expected(load: 2 * f, group: .triceps, after: 12))
        #expect(r[.biceps]!.percent == expected(load: 2 * f, group: .biceps, after: 12))
        #expect(r[.biceps]!.percent - r[.lats]!.percent >= 20)
        #expect(r[.triceps]!.percent - r[.chest]!.percent >= 20)
    }

    @Test func missingEndUsesStart() {
        let w = Workout(startedAt: F.date("2026-09-25T09:00:00Z"), name: "W",
                        entries: [WorkoutEntry(exerciseId: "0025", sets: F.sets(3))])
        #expect(recovery([w])[.chest]!.percent == 79)
    }

    @Test func statusBands() {
        #expect(RecoveryStatus(percent: 100) == .fresh)
        #expect(RecoveryStatus(percent: 90) == .fresh)
        #expect(RecoveryStatus(percent: 89) == .recovering)
        #expect(RecoveryStatus(percent: 50) == .recovering)
        #expect(RecoveryStatus(percent: 49) == .fatigued)
    }

    @Test func freshestPrefersTrainedRotationMostRecoveredThenLongestAgo() {
        let workouts = [
            F.workout("2026-09-10T08:00:00Z", [("0198", F.sets(3))]),       // lats (+ biceps, forearms) 16 d ago
            F.workout("2026-09-20T08:00:00Z", [("0313", F.sets(3))]),       // biceps (+ forearms) 6 d ago
            F.workout("2026-09-25T20:00:00Z", [("0025", F.sets(3))]),       // chest yesterday: recovering
            F.workout("2026-08-01T08:00:00Z", [("0043", F.sets(3))]),       // legs > 28 d ago: out of rotation
        ]
        let all = RecoveryModel.compute(workouts: workouts, exercise: F.lookup, now: now)
        let fresh = RecoveryModel.freshest(all, limited: [], now: now)
        #expect(fresh == [.upperBack, .lats, .biceps]) // the pull-down's muscles; chest is still recovering
        #expect(RecoveryModel.freshest(all, limited: [], now: now, count: 2) == [.upperBack, .lats])
        #expect(RecoveryModel.freshest(all, limited: [.biceps], now: now) == [.upperBack, .lats, .forearms])
        #expect(all.first { $0.group == .chest }!.status != .fresh)
        #expect(RecoveryModel.freshest(RecoveryModel.compute(workouts: [], exercise: F.lookup, now: now),
                                       limited: [], now: now).isEmpty)
    }
}
