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

    @Test func recoveryHoursScaleWithLoadAndGroupSize() {
        #expect(RecoveryModel.recoveryHours(load: 0.5, group: .chest) == 28)
        #expect(RecoveryModel.recoveryHours(load: 4, group: .chest) == 56)
        #expect(RecoveryModel.recoveryHours(load: 20, group: .chest) == 96)
        #expect(RecoveryModel.recoveryHours(load: 4, group: .biceps) == 42) // small groups: 0.75
        #expect(RecoveryModel.recoveryHours(load: 4, group: .quads) == 70) // big leg groups: 1.25
        #expect(RecoveryModel.recoveryHours(load: 20, group: .hamstrings) == 120)
    }

    @Test func moreSetsAddLessAndOneSessionNeverEmptiesAMuscle() {
        let three = RecoveryModel.sessionFatigue(load: 3), six = RecoveryModel.sessionFatigue(load: 6)
        #expect(abs(three - 0.9 * (1 - exp(-0.75))) < 1e-12)
        #expect(six > three && six - three < three)
        #expect(RecoveryModel.sessionFatigue(load: 100) < 0.9)
        #expect(RecoveryModel.sessionFatigue(load: 0) == 0)
    }

    @Test func fatigueFadesFastFirstThenSlowly() {
        #expect(RecoveryModel.remaining(0.8, elapsedHours: 0, hours: 48) == 0.8)
        #expect(RecoveryModel.remaining(0.8, elapsedHours: 24, hours: 48) == 0.2) // half the time: a quarter left
        #expect(RecoveryModel.remaining(0.8, elapsedHours: 48, hours: 48) == 0)
        #expect(RecoveryModel.remaining(0.8, elapsedHours: 60, hours: 48) == 0)
    }

    @Test func singleSession() {
        // 3 hard sets of bench ended 24 h ago: chest load 3 → 0.475 fatigue, 48 h → a quarter left.
        let w = F.workout("2026-09-25T08:00:00Z", [("0025", F.sets(3))])
        let r = recovery([w])
        let chest = r[.chest]!
        #expect(chest.percent == 88) // 1 − 0.9 × (1 − e^−0.75) × 0.25 = 0.8813
        #expect(chest.status == .recovering)
        #expect(chest.lastTrained == F.date("2026-09-25T09:00:00Z"))
        #expect(chest.recoveredAt == F.date("2026-09-25T09:00:00Z").addingTimeInterval(48 * 3_600))
        // Triceps as a secondary: load 1.5 over 27 h (small group) → all but recovered a day later.
        #expect(r[.triceps]!.percent == 100)
        #expect(r[.triceps]!.recoveredAt == nil)
        #expect(r[.triceps]!.lastTrained == F.date("2026-09-25T09:00:00Z"))
        #expect(r[.biceps]!.percent == 100)
    }

    @Test func rightAfterAHeavySessionTheMuscleIsTiredNotEmpty() {
        let w = F.workout("2026-09-26T07:00:00Z", [("0025", F.sets(12))]) // ended 1 h ago
        let chest = recovery([w])[.chest]!
        #expect(chest.percent == 16) // 1 − 0.9 × (1 − e^−3) × (95/96)²
        #expect(chest.status == .fatigued)
        #expect(chest.recoveredAt == F.date("2026-09-26T08:00:00Z").addingTimeInterval(96 * 3_600))
    }

    @Test func fullyRecoveredAfterTheWindow() {
        let w = F.workout("2026-09-22T08:00:00Z", [("0025", F.sets(4))]) // 4 sets → 56 h, ended 96 h ago
        let chest = recovery([w])[.chest]!
        #expect(chest.percent == 100)
        #expect(chest.recoveredAt == nil)
        #expect(chest.lastTrained == F.date("2026-09-22T09:00:00Z"))
    }

    @Test func sessionsCombineWithoutGoingPastEmpty() {
        let a = F.workout("2026-09-25T08:00:00Z", [("0025", F.sets(3))])
        let b = F.workout("2026-09-26T07:00:00Z", [("0662", F.sets(3, kg: 0, reps: 20))]) // push-ups, 1 h ago
        let chest = recovery([a, b])[.chest]!
        // a: 0.4749 × 0.25 = 0.1187; b: 0.4749 × (47/48)² = 0.4553 → 1 − 0.8813 × 0.5447 = 0.5200 fatigued.
        #expect(chest.percent == 48)
        #expect(chest.lastTrained == F.date("2026-09-26T08:00:00Z"))
        let many = (0..<4).map { _ in F.workout("2026-09-26T07:00:00Z", [("0025", F.sets(6))]) }
        let tired = recovery(many)[.chest]!.percent
        #expect(tired >= 0 && tired < 5)
    }

    @Test func bodyweightSetsLoadLikeAnyOther() {
        let w = F.workout("2026-09-25T08:00:00Z", [("0662", F.sets(3, kg: 0, reps: 20))])
        #expect(recovery([w])[.chest]!.percent == 88)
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

    @Test func rampUpSetsBeforeTheTopSetFatigueLittle() {
        // The owner's style: 60×11, 80×9, then 100×8 at RIR 1 — one hard set, not three.
        let ramp = F.workout("2026-09-26T07:00:00Z", [("0025", [
            WorkoutSet(weightKg: 60, reps: 11, done: true), WorkoutSet(weightKg: 80, reps: 9, done: true),
            WorkoutSet(weightKg: 100, reps: 8, done: true, rir: 1),
        ])])
        let three = F.workout("2026-09-26T07:00:00Z", [("0025", F.sets(3, kg: 100, reps: 8, rir: 1))])
        let one = F.workout("2026-09-26T07:00:00Z", [("0025", F.sets(1, kg: 100, reps: 8, rir: 1))])
        let rampChest = recovery([ramp])[.chest]!.percent
        #expect(rampChest > recovery([three])[.chest]!.percent)
        #expect(rampChest - recovery([one])[.chest]!.percent <= 6)
    }

    @Test func missingEndUsesStart() {
        let w = Workout(startedAt: F.date("2026-09-25T09:00:00Z"), name: "W",
                        entries: [WorkoutEntry(exerciseId: "0025", sets: F.sets(3))])
        #expect(recovery([w])[.chest]!.percent == 88)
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
        #expect(fresh == [.lats, .biceps, .forearms]) // chest is still recovering
        #expect(RecoveryModel.freshest(all, limited: [], now: now, count: 2) == [.lats, .biceps])
        // Shoulders, only a secondary of yesterday's bench, are fresh again by the morning.
        #expect(RecoveryModel.freshest(all, limited: [.biceps], now: now) == [.lats, .forearms, .shoulders])
        #expect(all.first { $0.group == .chest }!.status == .recovering)
        #expect(RecoveryModel.freshest(RecoveryModel.compute(workouts: [], exercise: F.lookup, now: now),
                                       limited: [], now: now).isEmpty)
    }
}
