import Foundation
import GymCore
import Testing
@testable import GymRollins

@Suite struct WorkoutTextTests {
    private func lb(_ v: Double) -> Double { UnitConverter.toKg(v, from: .lb) }
    private func entry(_ sets: [(Double, Int)], warmup: Bool = false) -> WorkoutEntry {
        WorkoutEntry(exerciseId: "x", sets: sets.map { WorkoutSet(weightKg: lb($0.0), reps: $0.1, done: true) })
    }

    @Test func equalSets() { #expect(WorkoutText.setsSummary(entry([(130, 10), (130, 10), (130, 10)]), unit: .lb) == "3 × 10 @ 130 lb") }
    @Test func varyingReps() { #expect(WorkoutText.setsSummary(entry([(44, 10), (44, 10), (44, 12)]), unit: .lb) == "10, 10, 12 @ 44 lb") }
    @Test func varyingWeights() { #expect(WorkoutText.setsSummary(entry([(25, 12), (27.5, 12)]), unit: .lb) == "12, 12 @ 25–27.5 lb") }
    @Test func bodyweight() { #expect(WorkoutText.setsSummary(entry([(0, 10), (0, 10), (0, 8)]), unit: .lb) == "10, 10, 8") }
    @Test func warmupsExcluded() {
        let e = WorkoutEntry(exerciseId: "x", sets: [WorkoutSet(weightKg: lb(45), reps: 10, done: true, warmup: true),
                                                      WorkoutSet(weightKg: lb(130), reps: 8, done: true)])
        #expect(WorkoutText.setsSummary(e, unit: .lb) == "1 × 8 @ 130 lb")
    }

    private func timedEntry(_ secs: [Int]) -> WorkoutEntry {
        WorkoutEntry(exerciseId: "plank", sets: secs.map { WorkoutSet(weightKg: 0, reps: 1, sec: $0, done: true) })
    }

    @Test func equalTimedSets() {
        #expect(WorkoutText.setsSummary(timedEntry([30, 30, 30]), unit: .lb, mode: .time) == "3 × 0:30")
    }

    @Test func varyingTimedSets() {
        #expect(WorkoutText.setsSummary(timedEntry([30, 45]), unit: .lb, mode: .time) == "0:30, 0:45")
    }

    private func cardioEntry(minutes: Double, distanceM: Double?) -> WorkoutEntry {
        WorkoutEntry(exerciseId: "run", sets: [WorkoutSet(weightKg: 0, reps: 1, minutes: minutes, distanceM: distanceM, done: true)])
    }

    @Test func cardioWithDistanceInKm() {
        #expect(WorkoutText.setsSummary(cardioEntry(minutes: 20, distanceM: 3_200), unit: .kg, mode: .cardio) == "20 min \u{00B7} 3.2 km")
    }

    @Test func cardioWithDistanceInMiles() {
        let entry = cardioEntry(minutes: 20, distanceM: SetFieldFormat.metersPerMile * 2)
        #expect(WorkoutText.setsSummary(entry, unit: .lb, mode: .cardio) == "20 min \u{00B7} 2 mi")
    }

    @Test func cardioWithoutDistance() {
        #expect(WorkoutText.setsSummary(cardioEntry(minutes: 20, distanceM: nil), unit: .kg, mode: .cardio) == "20 min")
    }

    // MARK: Photo strip

    private func done(_ id: String) -> WorkoutEntry {
        WorkoutEntry(exerciseId: id, sets: [WorkoutSet(weightKg: lb(100), reps: 8, done: true)])
    }

    @Test func photoStripKeepsOrderAndShowsEachExerciseOnce() {
        let strip = WorkoutText.photoStrip([done("bench"), done("curl"), done("bench")], limit: 5)
        #expect(strip.exerciseIds == ["bench", "curl"])
        #expect(strip.more == 0)
    }

    @Test func photoStripLeavesOutExercisesWithNoWorkingSet() {
        let skipped = WorkoutEntry(exerciseId: "dip", sets: [WorkoutSet(weightKg: lb(0), reps: 10, done: false)])
        let warmupOnly = WorkoutEntry(exerciseId: "row",
                                      sets: [WorkoutSet(weightKg: lb(45), reps: 10, done: true, warmup: true)])
        let strip = WorkoutText.photoStrip([skipped, done("squat"), warmupOnly], limit: 5)
        #expect(strip.exerciseIds == ["squat"])
        #expect(strip.more == 0)
    }

    @Test func photoStripCountsTheExercisesPastTheLimit() {
        let strip = WorkoutText.photoStrip(["a", "b", "c", "d", "e", "f", "g"].map(done), limit: 5)
        #expect(strip.exerciseIds == ["a", "b", "c", "d", "e"])
        #expect(strip.more == 2)
    }

    @Test func photoStripIsEmptyWithNoExercises() {
        let strip = WorkoutText.photoStrip([], limit: 5)
        #expect(strip.exerciseIds.isEmpty)
        #expect(strip.more == 0)
    }

    // MARK: Log card (Dnevnik)

    @Test func slovenianCounts() {
        #expect(WorkoutText.count(1, "serija", "seriji", "serije", "serij") == "1 serija")
        #expect(WorkoutText.count(2, "serija", "seriji", "serije", "serij") == "2 seriji")
        #expect(WorkoutText.count(4, "serija", "seriji", "serije", "serij") == "4 serije")
        #expect(WorkoutText.count(18, "serija", "seriji", "serije", "serij") == "18 serij")
        #expect(WorkoutText.count(101, "serija", "seriji", "serije", "serij") == "101 serija")
    }

    @Test func statsLineHasDurationSetsAndVolume() {
        let start = Date(timeIntervalSince1970: 1_796_000_000)
        let w = Workout(startedAt: start, endedAt: start.addingTimeInterval(73 * 60), name: "Upper", entries: [
            WorkoutEntry(exerciseId: "bench", sets: [
                WorkoutSet(weightKg: 40, reps: 10, done: true, warmup: true),
                WorkoutSet(weightKg: 100, reps: 8, done: true), WorkoutSet(weightKg: 100, reps: 7, done: true),
            ]),
        ])
        #expect(WorkoutText.statsLine(w, unit: .kg).hasPrefix("1 h 13 min \u{00B7} 2 seriji \u{00B7} 1"))
        #expect(WorkoutText.statsLine(w, unit: .kg).hasSuffix(" kg"))
        let empty = Workout(startedAt: start, endedAt: start.addingTimeInterval(5 * 60), name: "W")
        #expect(WorkoutText.statsLine(empty, unit: .kg) == "5 min \u{00B7} 0 serij")
    }

    @Test func bestSetIsTheStrongestByEstimated1RM() {
        let ramp = WorkoutEntry(exerciseId: "x", sets: [
            WorkoutSet(weightKg: 60, reps: 11, done: true), WorkoutSet(weightKg: 100, reps: 8, done: true),
            WorkoutSet(weightKg: 90, reps: 10, done: true), WorkoutSet(weightKg: 120, reps: 1, done: true, warmup: true),
        ])
        #expect(WorkoutText.bestSet(ramp, unit: .kg) == "100 kg \u{00D7} 8") // 100×8 ≈ 126.7 > 90×10 = 120
        #expect(WorkoutText.bestSet(entry([(0, 10), (0, 12)]), unit: .kg) == "\u{00D7} 12")
        #expect(WorkoutText.bestSet(WorkoutEntry(exerciseId: "x"), unit: .kg) == "")
    }
}

