import Foundation
import Testing
@testable import GymWatchLink

/// Made-up motion: the owner's recordings stay out of the repo (personal data), so the counter is tested on stretches
/// built from the shapes seen in them — reps as smooth swings of the wrist, rests, pauses, one-off movements.
enum MotionPart {
    /// The wrist held still.
    case rest(Double)
    /// `count` reps, `period` seconds each: the wrist turns by `size` g and back, with a push along it.
    case reps(Int, period: Double, size: Double = 0.8)
    /// One movement that isn't a rep (reaching for the handle, re-racking): a turn that stays.
    case move(Double, size: Double = 0.6)
    /// Walking: the arm swings once a stride of `period` seconds, and each of its two steps bounces the body.
    case walk(strides: Int, period: Double)
}

enum MadeUpMotion {
    static let rate = RepSampleBuffer.keptRate

    /// Six channels (gravity x y z, acceleration x y z) at 12.5 Hz.
    static func channels(_ parts: [MotionPart]) -> [[Double]] {
        var turn: [Double] = [] // how far the wrist is turned, in g along x
        var push: [Double] = []
        var bounce: [Double] = [] // up and down, along gravity
        var level = 0.0
        for part in parts {
            switch part {
            case .rest(let seconds):
                let count = Int(seconds * rate)
                turn += [Double](repeating: level, count: count)
                push += [Double](repeating: 0, count: count)
            case .reps(let reps, let period, let size):
                let count = Int(Double(reps) * period * rate)
                for index in 0..<count {
                    let phase = 2 * Double.pi * Double(index) / (period * rate)
                    turn.append(level + size * 0.5 * (1 - cos(phase)))
                    push.append(0.15 * size * sin(phase))
                }
            case .move(let seconds, let size):
                let count = Int(seconds * rate)
                for index in 0..<count {
                    let phase = Double.pi * Double(index) / Double(count)
                    turn.append(level + size * 0.5 * (1 - cos(phase)))
                    push.append(0.1 * size * sin(phase))
                }
                level += size
            case .walk(let strides, let period):
                let count = Int(Double(strides) * period * rate)
                for index in 0..<count {
                    let phase = 2 * Double.pi * Double(index) / (period * rate)
                    turn.append(level + 0.25 * (1 - cos(phase)))
                    push.append(0.05 * sin(phase))
                    while bounce.count < turn.count - 1 { bounce.append(0) }
                    bounce.append(0.15 * sin(2 * phase))
                }
            }
        }
        // A little unevenness, the same every run: a real wrist is never perfectly still.
        let wobble = turn.indices.map { 0.004 * sin(Double($0) * 0.731) + 0.003 * sin(Double($0) * 0.173) }
        let x = zip(turn, wobble).map { max(-1, min(1, $0 + $1)) }
        let z = x.map { -(max(0, 1 - $0 * $0)).squareRoot() }
        let y = wobble.map { $0 * 0.5 }
        while bounce.count < turn.count { bounce.append(0) }
        /// `own` with the bounce, which goes along gravity (`axis`).
        func bounced(_ own: [Double], _ axis: [Double]) -> [Double] {
            own.indices.map { index in own[index] + axis[index] * bounce[index] }
        }
        let half: [Double] = push.map { $0 * 0.5 }
        return [x, y, z, bounced(push, x), bounced(wobble, y), bounced(half, z)]
    }

    static func lastSet(_ parts: [MotionPart]) -> RepGroup? {
        RepCounter.lastSet(channels: channels(parts), rate: rate)
    }
}

@Suite struct RepCounterTests {
    @Test func countsTheRepsOfASet() throws {
        for reps in [5, 8, 10, 15, 20] {
            let group = try #require(MadeUpMotion.lastSet([.rest(20), .reps(reps, period: 2), .rest(12)]))
            #expect(group.reps == reps, "\(reps) reps of 2 s")
            #expect(abs(group.period - 2) < 0.2)
        }
    }

    @Test func countsSlowAndFastReps() throws {
        for period in [1.5, 2.5, 3.2, 4.0] {
            let group = try #require(MadeUpMotion.lastSet([.rest(15), .reps(9, period: period), .rest(10)]))
            #expect(group.reps == 9, "9 reps of \(period) s")
        }
    }

    @Test func countsSmallMovementsToo() throws {
        // A pulldown or a bench press hardly turns the wrist.
        let group = try #require(MadeUpMotion.lastSet([.rest(15), .reps(9, period: 2.2, size: 0.15), .rest(10)]))
        #expect(group.reps == 9)
    }

    @Test func tellsWhereTheSetWas() throws {
        let group = try #require(MadeUpMotion.lastSet([.rest(30), .reps(10, period: 2), .rest(15)]))
        #expect(group.start > 28 && group.start < 34)
        #expect(group.end > 46 && group.end < 52)
    }

    @Test func aShortPauseInTheSetIsCrossed() throws {
        // Four reps, a breath, the rest of the set (the owner's v-bar pushdowns).
        let group = try #require(MadeUpMotion.lastSet([.rest(15), .reps(4, period: 2), .rest(4), .reps(12, period: 2),
                                                       .rest(10)]))
        #expect(group.reps == 16)
    }

    @Test func theLastOfTwoSetsCounts() throws {
        // One-arm exercises: the other arm first, then the watch's arm.
        let group = try #require(MadeUpMotion.lastSet([.rest(10), .reps(12, period: 2), .rest(40),
                                                       .reps(7, period: 2.4), .rest(10)]))
        #expect(group.reps == 7)
        #expect(group.start > 70)
    }

    @Test func settingUpAndLettingGoAreNotReps() throws {
        let group = try #require(MadeUpMotion.lastSet([.rest(10), .move(1.5), .rest(2), .reps(10, period: 2), .rest(2),
                                                       .move(1.5, size: -0.6), .rest(10)]))
        #expect(group.reps == 10)
    }

    // MARK: Walking

    @Test func walkingBetweenSetsIsNotASet() throws {
        // A swing of the arm a stride, 1.2 s, half a minute of it (the owner's walk to the next machine: the counter
        // found 27 "reps"). It is a group, but not the set.
        let walk: [MotionPart] = [.rest(10), .walk(strides: 25, period: 1.2), .rest(10)]
        let groups = RepCounter.groups(channels: MadeUpMotion.channels(walk), rate: MadeUpMotion.rate)
        let found = try #require(groups.first)
        #expect(found.reps >= 20)
        #expect(found.isWalking())
        #expect(found.turn > 0.1)
        #expect(MadeUpMotion.lastSet(walk) == nil)
    }

    @Test func theSetBeforeAWalkStaysTheSet() throws {
        // Counted, not yet logged, and the owner walks off: the card keeps the set's reps.
        let group = try #require(MadeUpMotion.lastSet([.rest(10), .reps(9, period: 2.2), .rest(6),
                                                       .walk(strides: 20, period: 1.15), .rest(5)]))
        #expect(group.reps == 9)
        #expect(!group.isWalking())
    }

    @Test func theSetAfterAWalkCounts() throws {
        let group = try #require(MadeUpMotion.lastSet([.rest(5), .walk(strides: 22, period: 1.2), .rest(40),
                                                       .reps(12, period: 1.9), .rest(8)]))
        #expect(group.reps == 12)
    }

    @Test func fastRepsWithAStillWristAreASet() throws {
        // Calf presses, 1.3 s each: the hands hold the handles, the wrist doesn't turn (gravity moves by 0.02 g).
        var channels = MadeUpMotion.channels([.rest(15), .reps(18, period: 1.3), .rest(10)])
        let turning = channels[0]
        let mean = turning.reduce(0, +) / Double(turning.count)
        channels[3] = turning.map { 0.2 * ($0 - mean) }       // the push the legs give, along one axis
        channels[0] = turning.map { mean + 0.02 * ($0 - mean) } // the wrist all but still
        channels[2] = channels[0].map { -(max(0, 1 - $0 * $0)).squareRoot() }
        let group = try #require(RepCounter.lastSet(channels: channels, rate: MadeUpMotion.rate))
        #expect(group.reps == 18)
        #expect(group.turn < 0.03)
        #expect(!group.isWalking())
    }

    @Test func fastCurlsAreASetThoughTheyKeepAStridesPace() throws {
        // The owner's hammer curls of 2026-12-11 (16 in 1.44 s each) and lateral raises of 12-15: taken for walking
        // until 2026-12-22. A rep goes up and down once, a stride twice.
        let group = try #require(MadeUpMotion.lastSet([.rest(15), .reps(16, period: 1.44, size: 0.5), .rest(10)]))
        #expect(group.reps == 16)
        #expect(group.period < 1.5 && group.turn > 0.1)
        #expect(group.stepRatio < 0.4)
        #expect(!group.isWalking())
    }

    @Test func walkingIsAStridesPaceWithTheWristTurning() {
        let settings = RepCounterSettings()
        func group(period: Double, turn: Double) -> RepGroup {
            RepGroup(start: 0, end: 20, reps: 15, period: period, turn: turn)
        }
        #expect(group(period: 1.12, turn: 0.14).isWalking(settings)) // the owner's walking: 1.12 to 1.36 s, 0.14 up
        #expect(group(period: 1.36, turn: 0.45).isWalking(settings))
        #expect(!group(period: 1.6, turn: 0.38).isWalking(settings)) // his fastest sets (hammer curls)
        #expect(!group(period: 1.28, turn: 0.02).isWalking(settings)) // calf press
        #expect(!group(period: 2.0, turn: 0.6).isWalking(settings))
        func fast(_ stepRatio: Double) -> RepGroup {
            RepGroup(start: 0, end: 20, reps: 15, period: 1.44, turn: 0.44, stepRatio: stepRatio)
        }
        #expect(!fast(0.28).isWalking(settings)) // the bounciest of his fast sets
        #expect(fast(0.48).isWalking(settings)) // the smoothest of his walking
    }

    @Test func turnIsTheGravitysSpreadOverTheGroupOnly() {
        // Gravity x swings ±0.3 in samples 10...29 and rests elsewhere.
        var x = [Double](repeating: 0.5, count: 40)
        for index in 10..<30 { x[index] = index % 2 == 0 ? 0.8 : 0.2 }
        let still = [Double](repeating: 0, count: 40)
        let channels = [x, still, still, still, still, still]
        #expect(abs(RepCounter.turn(channels, from: 10, through: 29) - 0.3) < 1e-9)
        #expect(RepCounter.turn(channels, from: 0, through: 9) == 0)
        #expect(RepCounter.turn(channels, from: 30, through: 45) == 0, "out of range")
    }

    @Test func fewerThanFourRepsAreNotOffered() {
        #expect(MadeUpMotion.lastSet([.rest(20), .reps(3, period: 2), .rest(20)]) == nil)
    }

    @Test func aStillWristCountsNothing() {
        #expect(MadeUpMotion.lastSet([.rest(60)]) == nil)
        #expect(RepCounter.groups(channels: MadeUpMotion.channels([.rest(60)]), rate: MadeUpMotion.rate).isEmpty)
    }

    @Test func oneOffMovementsCountNothing() {
        #expect(MadeUpMotion.lastSet([.rest(10), .move(2), .rest(15), .move(1.5, size: -0.4), .rest(20)]) == nil)
    }

    @Test func tooLittleMotionOrTheWrongShapeCountsNothing() {
        #expect(RepCounter.groups(channels: [], rate: 12.5).isEmpty)
        #expect(RepCounter.groups(channels: MadeUpMotion.channels([.rest(4)]), rate: MadeUpMotion.rate).isEmpty)
        var uneven = MadeUpMotion.channels([.rest(30)])
        uneven[2].removeLast()
        #expect(RepCounter.groups(channels: uneven, rate: MadeUpMotion.rate).isEmpty)
        #expect(RepCounter.groups(channels: MadeUpMotion.channels([.rest(30)]), rate: 0).isEmpty)
    }

    @Test func theSameMotionAlwaysCountsTheSame() {
        let parts: [MotionPart] = [.rest(12), .reps(11, period: 1.9), .rest(9)]
        #expect(MadeUpMotion.lastSet(parts) == MadeUpMotion.lastSet(parts))
    }
}

@Suite struct RepSignalTests {
    @Test func peaksAreLocalMaximaAFlatTopOnce() {
        #expect(RepSignal.peaks([0, 1, 0, 2, 2, 2, 0, 1, 3], distance: 1) == [1, 4])
        #expect(RepSignal.peaks([3, 2, 1], distance: 1).isEmpty)
    }

    @Test func ofTwoClosePeaksTheHigherStays() {
        #expect(RepSignal.peaks([0, 1, 0, 3, 0, 1, 0, 0, 0, 2, 0], distance: 3) == [3, 9])
    }

    @Test func prominenceIsTheHeightAboveTheHigherFoot() {
        let values: [Double] = [0, 5, 2, 4, 1, 6, 0]
        #expect(RepSignal.prominence(values, at: 3, span: 100) == 2) // 4 above the 2 on its left
        #expect(RepSignal.prominence(values, at: 1, span: 100) == 4) // 5 above the 1 before the higher 6
        #expect(RepSignal.prominence(values, at: 5, span: 100) == 6)
        #expect(RepSignal.prominence(values, at: 5, span: 2) == 5)   // looking one sample each way only
    }

    @Test func bandPassKeepsRepSpeedsAndDropsTheRest() {
        let rate = 12.5
        func size(of frequency: Double) -> Double {
            let wave = (0..<1_000).map { 1 + sin(2 * Double.pi * frequency * Double($0) / rate) }
            let out = RepSignal.bandPass(wave, rate: rate, low: 0.08, high: 1.5)
            return out[300..<700].map(abs).max() ?? 0
        }
        #expect(size(of: 0.5) > 0.9)   // a 2 s rep passes whole
        #expect(size(of: 4) < 0.1)     // shaking doesn't
        #expect(size(of: 0.005) < 0.1) // nor a slow change of posture
        let still = RepSignal.bandPass([Double](repeating: 1, count: 500), rate: rate, low: 0.08, high: 1.5)
        #expect(still.map(abs).max() ?? 1 < 1e-9, "a wrist resting at 1 g gives nothing, also at the ends")
    }

    @Test func mainDirectionIsWhereTheMotionIs() {
        let wave = (0..<200).map { sin(Double($0) * 0.3) }
        let x = [wave.map { $0 * 0.6 }, wave.map { $0 * 0.8 }, [Double](repeating: 0.2, count: 200)]
        let direction = RepSignal.mainDirection(x, range: 0..<200)
        #expect(abs(abs(direction[0]) - 0.6) < 1e-6)
        #expect(abs(abs(direction[1]) - 0.8) < 1e-6)
        #expect(abs(direction[2]) < 1e-6)
    }

    @Test func medianOfNothingIsZero() {
        #expect(RepSignal.median([]) == 0)
        #expect(RepSignal.median([3, 1, 2]) == 2)
        #expect(RepSignal.median([4, 1, 2, 3]) == 2.5)
    }
}

@Suite struct RepSampleBufferTests {
    func vector(_ value: Double) -> MotionVector { MotionVector(x: value, y: value, z: value) }

    @Test func everyFourSamplesBecomeTheirMean() {
        let buffer = RepSampleBuffer(sampleRate: 50, seconds: 10)
        #expect(buffer.rate == 12.5)
        for value in [1.0, 2, 3, 4, 10, 10, 10, 10, 99] { buffer.append(acceleration: vector(value), gravity: vector(-value)) }
        let latest = buffer.latest(seconds: 10)
        #expect(latest.count == RepCounter.channelCount)
        #expect(latest[0] == [-2.5, -10]) // gravity first
        #expect(latest[3] == [2.5, 10])   // then acceleration; the ninth sample waits for three more
    }

    @Test func keepsTheNewestAndForgetsTheOldest() {
        let buffer = RepSampleBuffer(sampleRate: 12.5, seconds: 0.8) // ten rows
        for value in 0..<25 { buffer.append(acceleration: vector(Double(value)), gravity: vector(0)) }
        #expect(buffer.latest(seconds: 100)[3] == (15..<25).map(Double.init))
        #expect(buffer.latest(seconds: 0.32)[3] == [21, 22, 23, 24])
        #expect(buffer.latest(seconds: 0)[3].isEmpty)
    }

    @Test func resetEmptiesItAndSamplesThatAreNotNumbersAreDropped() {
        let buffer = RepSampleBuffer(sampleRate: 12.5, seconds: 10)
        buffer.append(acceleration: vector(1), gravity: vector(1))
        buffer.append(acceleration: vector(.nan), gravity: vector(1))
        #expect(buffer.latest(seconds: 10)[0] == [1])
        buffer.reset()
        #expect(buffer.latest(seconds: 10)[0].isEmpty)
    }

    @Test func countsASetFedSampleBySample() throws {
        // The whole path of the watch: 50 Hz samples in, the set's reps out.
        let buffer = RepSampleBuffer()
        let channels = MadeUpMotion.channels([.rest(20), .reps(10, period: 2), .rest(8)])
        for index in channels[0].indices {
            for _ in 0..<4 { // each kept row stands for four samples
                buffer.append(acceleration: MotionVector(x: channels[3][index], y: channels[4][index], z: channels[5][index]),
                              gravity: MotionVector(x: channels[0][index], y: channels[1][index], z: channels[2][index]))
            }
        }
        let group = try #require(RepCounter.lastSet(channels: buffer.latest(seconds: 180), rate: buffer.rate))
        #expect(group.reps == 10)
    }
}
