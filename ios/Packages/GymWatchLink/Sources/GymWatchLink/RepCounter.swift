import Foundation

// Automatic rep counting (step 2): counts the reps of a set from the watch's motion, so the set's card can offer the
// counted reps instead of the planned ones. Built on the owner's own recordings (2026-12-04 and 2026-12-06, 33 sets):
// offline it was within one rep on about three sets of four. It only ever suggests; the owner confirms or corrects.
//
// How it counts, on a stretch of motion (the time since the last logged set):
//   1. Six channels: gravity x y z (how the wrist is turned) and user acceleration x y z, band-passed to rep speeds.
//   2. A seed: an 8 s window whose motion repeats (the channels' autocorrelation has a clear peak at one period).
//   3. The seed's main direction of motion; the whole stretch is projected on it, which gives one curve.
//   4. Reps are that curve's peaks: about as big as the seed's, chained while they keep coming at the seed's pace (a
//      short pause in the set is crossed when reps follow it). Peaks at either end whose movement doesn't look like
//      the seed's reps (setting up, re-racking, letting go) are dropped.
// Peaks and valleys are both counted and the larger number wins: which of the two is "the top of a rep" depends on the
// exercise, and the other side misses one at the set's ends.
//
// Walking repeats too: the arm swings once a stride. A group at a stride's pace whose wrist turns with it is walking,
// not a set (`RepGroup.isWalking`): on the owner's four recordings (2026-12-04 to 12-10, 78 sets) that was every
// group of 17 to 41 "reps" found between sets, and none of the sets. Two fast sets of his (hammer curls and lateral
// raises, 1.44 s a rep) did look like it; what tells them apart is the step: walking bounces up and down twice a
// stride, a rep once (`RepGroup.stepRatio`, ten recordings, 2026-12-22).

/// A run of reps found in a stretch of motion.
public struct RepGroup: Sendable, Equatable {
    /// Seconds from the stretch's start to the group's first and last counted peak.
    public let start: Double
    public let end: Double
    public let reps: Int
    /// Seconds per rep in the seed.
    public let period: Double
    /// How much the wrist turned over the group, g: the gravity vector's spread around its mean (root mean square).
    /// A swinging arm or a curl is 0.15 to 0.7; a hand that holds a bar or a handle still, under 0.03.
    public let turn: Double
    /// The up-and-down motion at two beats a period over that at one. Walking has a step per foot, two a stride:
    /// 0.48 and up on the owner's recordings. A rep goes up and down once: his fast sets were 0.28 at most.
    public let stepRatio: Double

    public init(start: Double, end: Double, reps: Int, period: Double, turn: Double = 0,
                stepRatio: Double = .infinity) {
        self.stepRatio = stepRatio
        self.start = start
        self.end = end
        self.reps = reps
        self.period = period
        self.turn = turn
    }

    /// Walking, not reps: one swing of the arm a stride (1.0 to 1.4 s), the wrist turning with it, and two steps in
    /// it. The owner's sets are nearly all 1.6 s a rep and slower. The faster ones: calf press (1.3 s) keeps the
    /// hands still on the handles, which is what `walkingMinTurn` lets through, and light curls and raises (1.44 s)
    /// have no second beat, which is what `walkingMinStepRatio` does.
    public func isWalking(_ settings: RepCounterSettings = RepCounterSettings()) -> Bool {
        period <= settings.walkingMaxPeriod && turn >= settings.walkingMinTurn
            && stepRatio >= settings.walkingMinStepRatio
    }
}

public struct RepCounterSettings: Sendable, Equatable {
    /// The band reps live in, Hz: a slow grinding rep takes ~6 s, a fast one ~1.3 s (and its shape needs the octave above).
    public var lowCut = 0.08
    public var highCut = 1.5
    /// Seed window and the step it slides by, seconds.
    public var seedWindow = 8.0
    public var seedStep = 0.5
    /// A seed's autocorrelation peak (0...1) and its motion's size (g, all channels) must reach these. The owner's
    /// sets all repeat far more strongly than 0.75; below it, walking about between sets started to count.
    public var minStrength = 0.75
    public var minMotion = 0.04
    /// Rep periods looked for, seconds.
    public var minPeriod = 1.0
    public var maxPeriod = 4.5
    /// A counted peak's size relative to the seed's reps.
    public var minSize = 0.5
    public var maxSize = 1.7
    /// Neighbouring reps are at most this many periods apart (or this many times the run's recent gaps)…
    public var regularGap = 1.8
    public var slowingGap = 1.8
    /// …and a pause of up to a period plus this many seconds is crossed when at least `repsAfterPause` reps follow.
    public var pause = 5.0
    public var repsAfterPause = 2
    /// How alike a peak's movement must be to the seed's reps (correlation, and size along it) to stay at a run's end.
    public var minMatch = 0.55
    public var minGain = 0.35
    /// A suggestion needs more than three reps in a row (owner, 2026-12-04).
    public var minReps = 4
    /// A group this fast (seconds per rep) whose wrist turns this much (g, `RepGroup.turn`) is walking. Between the
    /// owner's walking (1.12 to 1.36 s, turn 0.14 and up) and his sets (1.6 s and up; calf press 1.28 s at 0.02).
    public var walkingMaxPeriod = 1.45
    public var walkingMinTurn = 0.08
    /// …unless it bounces only once a period (`RepGroup.stepRatio`): then it is a fast set.
    public var walkingMinStepRatio = 0.4

    public init() {}
}

public enum RepCounter {
    /// Channels in a stretch: gravity x y z, acceleration x y z.
    public static let channelCount = 6

    /// The rep groups in a stretch of motion, in time order.
    /// - Parameters:
    ///   - channels: `channelCount` arrays of equal length, evenly spaced samples in g.
    ///   - rate: samples per second.
    public static func groups(channels: [[Double]], rate: Double,
                              settings: RepCounterSettings = RepCounterSettings()) -> [RepGroup] {
        guard channels.count == channelCount, rate > 0, let count = channels.first?.count,
              channels.allSatisfy({ $0.count == count }) else { return [] }
        let window = Int((settings.seedWindow * rate).rounded())
        guard window >= 8, count >= window else { return [] }
        let filtered = channels.map { RepSignal.bandPass($0, rate: rate, low: settings.lowCut, high: settings.highCut) }
        var covered = [Bool](repeating: false, count: count)
        var found: [RepGroup] = []
        for seed in seeds(filtered, rate: rate, window: window, settings: settings) {
            let taken = covered[seed.start..<seed.start + window].reduce(0) { $0 + ($1 ? 1 : 0) }
            guard Double(taken) <= 0.3 * Double(window) else { continue }
            guard let group = group(from: seed, in: filtered, rate: rate, window: window, settings: settings) else {
                continue
            }
            let half = Int(seed.period * rate / 2)
            for index in max(0, group.first - half)..<min(count, group.last + half) { covered[index] = true }
            found.append(RepGroup(start: Double(group.first) / rate, end: Double(group.last) / rate,
                                  reps: group.reps, period: seed.period,
                                  turn: turn(channels, from: group.first, through: group.last),
                                  stepRatio: stepRatio(channels, from: group.first, through: group.last,
                                                       period: seed.period, rate: rate)))
        }
        return found.sorted { $0.start < $1.start }
    }

    /// The set just done: the last group with enough reps that isn't walking (owner, 2026-12-10: no window, and no
    /// count on the card, for walking about between sets).
    public static func lastSet(channels: [[Double]], rate: Double,
                               settings: RepCounterSettings = RepCounterSettings()) -> RepGroup? {
        groups(channels: channels, rate: rate, settings: settings)
            .last { $0.reps >= settings.minReps && !$0.isWalking(settings) }
    }

    /// `RepGroup.turn` of the samples `first...last`: the spread of the gravity channels (the first three, as they
    /// came, unfiltered) around their means.
    static func turn(_ channels: [[Double]], from first: Int, through last: Int) -> Double {
        guard first >= 0, last >= first, channels.count >= 3, last < channels[0].count else { return 0 }
        let count = Double(last - first + 1)
        var sum = 0.0
        for channel in 0..<3 {
            var mean = 0.0
            for index in first...last { mean += channels[channel][index] }
            mean /= count
            for index in first...last {
                let value = channels[channel][index] - mean
                sum += value * value
            }
        }
        return (sum / count).squareRoot()
    }

    /// `RepGroup.stepRatio` of the samples `first...last`: the acceleration along gravity, its power around two beats
    /// a period over that around one (each summed over five frequencies within a tenth of it).
    static func stepRatio(_ channels: [[Double]], from first: Int, through last: Int, period: Double,
                          rate: Double) -> Double {
        guard first >= 0, last > first, channels.count == channelCount, last < channels[0].count, period > 0 else {
            return .infinity
        }
        var vertical = [Double](repeating: 0, count: last - first + 1)
        for axis in 0..<3 {
            for index in vertical.indices {
                vertical[index] += channels[axis][first + index] * channels[axis + 3][first + index]
            }
        }
        let mean = vertical.reduce(0, +) / Double(vertical.count)
        for index in vertical.indices { vertical[index] -= mean }
        func power(around frequency: Double) -> Double {
            let factors: [Double] = [0.9, 0.95, 1, 1.05, 1.1]
            var total = 0.0
            for factor in factors {
                let omega: Double = 2 * Double.pi * frequency * factor / rate
                var real = 0.0
                var imaginary = 0.0
                for index in vertical.indices {
                    let angle: Double = omega * Double(index)
                    real += vertical[index] * cos(angle)
                    imaginary += vertical[index] * sin(angle)
                }
                total += real * real + imaginary * imaginary
            }
            return total
        }
        return power(around: 2 / period) / (power(around: 1 / period) + 1e-12)
    }

    // MARK: Seeds

    struct Seed {
        let start: Int
        let period: Double
        let strength: Double
    }

    /// Windows whose motion repeats, strongest first.
    static func seeds(_ x: [[Double]], rate: Double, window: Int, settings: RepCounterSettings) -> [Seed] {
        let count = x[0].count
        let step = max(1, Int((settings.seedStep * rate).rounded()))
        let low = max(1, Int(settings.minPeriod * rate))
        let high = min(Int(settings.maxPeriod * rate), window / 2 + 1)
        guard high > low + 2 else { return [] }
        var result: [Seed] = []
        var start = 0
        var segment = [[Double]](repeating: [Double](repeating: 0, count: window), count: x.count)
        while start + window <= count {
            defer { start += step }
            var energy = 0.0
            for channel in x.indices {
                var mean = 0.0
                for index in 0..<window { mean += x[channel][start + index] }
                mean /= Double(window)
                for index in 0..<window {
                    let value = x[channel][start + index] - mean
                    segment[channel][index] = value
                    energy += value * value
                }
            }
            guard (energy / Double(window)).squareRoot() >= settings.minMotion else { continue }
            // Autocorrelation over all channels, 1 at lag 0, corrected for the shorter overlap at longer lags.
            var correlation = [Double](repeating: 0, count: high - low)
            for lag in low..<high {
                var sum = 0.0
                for channel in segment.indices {
                    let values = segment[channel]
                    for index in 0..<(window - lag) { sum += values[index] * values[index + lag] }
                }
                correlation[lag - low] = sum / energy / (1 - Double(lag) / Double(window))
            }
            let peaks = (1..<(correlation.count - 1)).filter {
                correlation[$0] > correlation[$0 - 1] && correlation[$0] >= correlation[$0 + 1]
            }
            guard let best = peaks.max(by: { correlation[$0] < correlation[$1] }) else { continue }
            // The first peak nearly as high as the best: the period itself, not a multiple of it.
            let chosen = peaks.first { correlation[$0] >= 0.8 * correlation[best] } ?? best
            guard correlation[chosen] >= settings.minStrength else { continue }
            result.append(Seed(start: start, period: Double(chosen + low) / rate, strength: correlation[chosen]))
        }
        // Strongest first; of equal ones the earlier (a stable order, so the same motion always counts the same).
        return result.sorted { $0.strength != $1.strength ? $0.strength > $1.strength : $0.start < $1.start }
    }

    // MARK: One group

    /// The reps around a seed: first and last counted peak (sample indices) and the count.
    static func group(from seed: Seed, in x: [[Double]], rate: Double, window: Int,
                      settings: RepCounterSettings) -> (first: Int, last: Int, reps: Int)? {
        let inside = seed.start..<(seed.start + window)
        let direction = RepSignal.mainDirection(x, range: inside)
        let count = x[0].count
        var curve = [Double](repeating: 0, count: count)
        for channel in x.indices {
            let weight = direction[channel]
            for index in 0..<count { curve[index] += weight * x[channel][index] }
        }
        let period = seed.period
        let distance = max(1, Int(0.5 * period * rate))
        let span = Int(2.5 * period * rate)
        let regular = Int(settings.regularGap * period * rate)
        let pause = Int((period + settings.pause) * rate)
        let expected = max(2, Int((settings.seedWindow / period).rounded()))
        var runs: [[Int]] = []
        for sign in [1.0, -1.0] {
            let signed = sign == 1 ? curve : curve.map { -$0 }
            let peaks = RepSignal.peaks(signed, distance: distance)
            let sizes = peaks.map { RepSignal.prominence(signed, at: $0, span: span) }
            let seedSizes = zip(peaks, sizes).filter { inside.contains($0.0) }.map(\.1).sorted(by: >)
            guard seedSizes.count >= 2 else {
                runs.append([])
                continue
            }
            // The seed's own reps are its biggest peaks: as many as periods fit in it.
            let reference = RepSignal.median(Array(seedSizes.prefix(expected)))
            let sized = zip(peaks, sizes)
                .filter { $0.1 >= settings.minSize * reference && $0.1 <= settings.maxSize * reference }
                .map(\.0)
            let run = chain(sized, inside: inside, regular: regular, pause: pause, settings: settings)
            runs.append(trimEnds(run, of: x, inside: inside, half: Int(0.45 * period * rate), settings: settings))
        }
        let reps = max(runs[0].count, runs[1].count)
        let all = runs[0] + runs[1]
        guard reps >= 2, let first = all.min(), let last = all.max() else { return nil }
        return (first, last, reps)
    }

    /// The peaks reachable from those inside the seed.
    static func chain(_ peaks: [Int], inside: Range<Int>, regular: Int, pause: Int,
                      settings: RepCounterSettings) -> [Int] {
        let seeded = peaks.indices.filter { inside.contains(peaks[$0]) }
        guard var low = seeded.first, var high = seeded.last else { return [] }
        /// Regular peaks from `index` on, walking by `step`.
        func runLength(from index: Int, step: Int) -> Int {
            var index = index
            var length = 1
            while peaks.indices.contains(index + step), abs(peaks[index + step] - peaks[index]) <= regular {
                index += step
                length += 1
            }
            return length
        }
        /// The gap allowed next to the run's end: reps slow down as a set goes on.
        func allowed(atEnd: Bool) -> Int {
            guard high > low else { return regular }
            let gaps = (low..<high).map { peaks[$0 + 1] - peaks[$0] }
            let recent = Array(atEnd ? gaps.suffix(3) : gaps.prefix(3)).map(Double.init)
            return max(regular, Int(settings.slowingGap * RepSignal.median(recent)))
        }
        while low > 0 {
            let gap = peaks[low] - peaks[low - 1]
            guard gap <= allowed(atEnd: false)
                    || (gap <= pause && runLength(from: low - 1, step: -1) >= settings.repsAfterPause) else { break }
            low -= 1
        }
        while high < peaks.count - 1 {
            let gap = peaks[high + 1] - peaks[high]
            guard gap <= allowed(atEnd: true)
                    || (gap <= pause && runLength(from: high + 1, step: 1) >= settings.repsAfterPause) else { break }
            high += 1
        }
        return Array(peaks[low...high])
    }

    /// Drops peaks at the run's ends whose movement (all channels, one period around the peak) doesn't look like the
    /// seed's reps: setting up, re-racking and letting go are single movements of another shape.
    static func trimEnds(_ run: [Int], of x: [[Double]], inside: Range<Int>, half: Int,
                         settings: RepCounterSettings) -> [Int] {
        guard run.count >= 3, half >= 2 else { return run }
        let count = x[0].count
        /// The movement around a peak, each channel around its own mean, channels one after another.
        func cut(_ peak: Int) -> [Double]? {
            guard peak - half >= 0, peak + half <= count else { return nil }
            var values: [Double] = []
            values.reserveCapacity(x.count * 2 * half)
            for channel in x.indices {
                let slice = x[channel][(peak - half)..<(peak + half)]
                let mean = slice.reduce(0, +) / Double(slice.count)
                values.append(contentsOf: slice.map { $0 - mean })
            }
            return values
        }
        let seedCuts = run.filter { inside.contains($0) }.compactMap(cut)
        guard seedCuts.count >= 2 else { return run }
        let length = seedCuts[0].count
        let template = (0..<length).map { index in RepSignal.median(seedCuts.map { $0[index] }) }
        let templateEnergy = template.reduce(0) { $0 + $1 * $1 }
        guard templateEnergy > 1e-12 else { return run }
        func fits(_ peak: Int) -> Bool {
            guard let values = cut(peak) else { return false }
            let energy = values.reduce(0) { $0 + $1 * $1 }
            guard energy > 1e-12 else { return false }
            var dot = 0.0
            for index in 0..<length { dot += values[index] * template[index] }
            return dot / (energy * templateEnergy).squareRoot() >= settings.minMatch
                && dot / templateEnergy >= settings.minGain
        }
        var low = 0
        var high = run.count - 1
        while low < high, !fits(run[low]) { low += 1 }
        while high > low, !fits(run[high]) { high -= 1 }
        return Array(run[low...high])
    }
}

/// The signal tools the counter is made of.
enum RepSignal {
    /// Second-order sections of a filter, run forwards then backwards so nothing is shifted in time.
    struct Biquad {
        let b0, b1, b2, a1, a2: Double

        /// Butterworth low-pass or high-pass at `cutoff` Hz.
        static func butterworth(cutoff: Double, rate: Double, highPass: Bool) -> Biquad {
            let omega = 2 * Double.pi * cutoff / rate
            let alpha = sin(omega) / 2.0.squareRoot() // Q = 1/√2
            let cosine = cos(omega)
            let a0 = 1 + alpha
            let edge = highPass ? (1 + cosine) / 2 : (1 - cosine) / 2
            return Biquad(b0: edge / a0, b1: (highPass ? -2 : 2) * edge / a0, b2: edge / a0,
                          a1: -2 * cosine / a0, a2: (1 - alpha) / a0)
        }

        func run(_ input: [Double]) -> [Double] {
            var output = [Double](repeating: 0, count: input.count)
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            for index in input.indices {
                let x0 = input[index]
                let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                output[index] = y0
                x2 = x1
                x1 = x0
                y2 = y1
                y1 = y0
            }
            return output
        }
    }

    /// `values` between `low` and `high` Hz, zero-phase. The ends are padded with the signal mirrored around its end
    /// values, and each pass starts from its first value, so a channel resting at 1 g doesn't ring at the start.
    static func bandPass(_ values: [Double], rate: Double, low: Double, high: Double) -> [Double] {
        guard values.count > 2 else { return values }
        let sections = [Biquad.butterworth(cutoff: low, rate: rate, highPass: true),
                        Biquad.butterworth(cutoff: high, rate: rate, highPass: false)]
        let pad = min(values.count - 1, Int(rate / low))
        let first = values[0]
        let last = values[values.count - 1]
        var padded: [Double] = []
        padded.reserveCapacity(values.count + 2 * pad)
        for index in stride(from: pad, to: 0, by: -1) { padded.append(2 * first - values[index]) }
        padded.append(contentsOf: values)
        for index in 1...pad { padded.append(2 * last - values[values.count - 1 - index]) }
        for _ in 0..<2 {
            let start = padded[0]
            var pass = padded.map { $0 - start }
            for section in sections { pass = section.run(pass) }
            padded = pass.reversed()
        }
        return Array(padded[pad..<(pad + values.count)])
    }

    /// The direction (unit vector over the channels) the motion in `range` varies most along.
    static func mainDirection(_ x: [[Double]], range: Range<Int>) -> [Double] {
        let size = x.count
        let means = x.map { channel in channel[range].reduce(0, +) / Double(range.count) }
        var covariance = [[Double]](repeating: [Double](repeating: 0, count: size), count: size)
        for a in 0..<size {
            for b in a..<size {
                var sum = 0.0
                for index in range { sum += (x[a][index] - means[a]) * (x[b][index] - means[b]) }
                covariance[a][b] = sum
                covariance[b][a] = sum
            }
        }
        // Power iteration from the channel that varies most: the top eigenvector of a 6 × 6 matrix.
        let start = (0..<size).max { covariance[$0][$0] < covariance[$1][$1] } ?? 0
        var vector = covariance[start]
        for _ in 0..<200 {
            let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard norm > 1e-15 else { break }
            let unit = vector.map { $0 / norm }
            let next = (0..<size).map { row in (0..<size).reduce(0) { $0 + covariance[row][$1] * unit[$1] } }
            let change = zip(next, vector).reduce(0) { $0 + abs($1.0 - $1.1) }
            vector = next
            if change < 1e-12 * norm { break }
        }
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm > 1e-15 else {
            var unit = [Double](repeating: 0, count: size)
            unit[start] = 1
            return unit
        }
        return vector.map { $0 / norm }
    }

    /// Local maxima at least `distance` samples apart: of two closer ones the higher stays. A flat top counts once,
    /// at its middle.
    static func peaks(_ values: [Double], distance: Int) -> [Int] {
        var found: [Int] = []
        var index = 1
        while index < values.count - 1 {
            guard values[index] > values[index - 1] else {
                index += 1
                continue
            }
            var end = index
            while end < values.count - 1, values[end + 1] == values[index] { end += 1 }
            if end < values.count - 1, values[end + 1] < values[index] { found.append((index + end) / 2) }
            index = end + 1
        }
        guard distance > 1 else { return found }
        var keep = [Bool](repeating: true, count: found.count)
        // Highest first; of equal heights the later one (scipy's order, which the tuning was done with).
        let order = found.indices.sorted {
            values[found[$0]] != values[found[$1]] ? values[found[$0]] > values[found[$1]] : $0 > $1
        }
        for position in order where keep[position] {
            var before = position - 1
            while before >= 0, found[position] - found[before] < distance {
                keep[before] = false
                before -= 1
            }
            var after = position + 1
            while after < found.count, found[after] - found[position] < distance {
                keep[after] = false
                after += 1
            }
        }
        return found.indices.filter { keep[$0] }.map { found[$0] }
    }

    /// How far a peak stands above the higher of the lowest points beside it, looking `span` samples wide and no
    /// further than the next higher point.
    static func prominence(_ values: [Double], at peak: Int, span: Int) -> Double {
        let half = max(1, span / 2)
        let lowest = max(0, peak - half)
        let highest = min(values.count - 1, peak + half)
        var left = values[peak]
        var index = peak
        while index >= lowest, values[index] <= values[peak] {
            left = min(left, values[index])
            index -= 1
        }
        var right = values[peak]
        index = peak
        while index <= highest, values[index] <= values[peak] {
            right = min(right, values[index])
            index += 1
        }
        return values[peak] - max(left, right)
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}

/// The last minutes of the watch's motion, thinned out for the counter: every `factor` samples become one (their
/// mean), kept in a ring. Filled on the motion queue and read from elsewhere, hence the lock.
public final class RepSampleBuffer: @unchecked Sendable {
    /// Samples per second kept.
    public let rate: Double
    private let factor: Int
    private let capacity: Int
    private let lock = NSLock()
    private var ring: [[Double]]
    /// Where the next row goes, and how many rows are filled.
    private var head = 0
    private var filled = 0
    private var sums = [Double](repeating: 0, count: RepCounter.channelCount)
    private var pending = 0

    /// 12.5 Hz is plenty for motion below 1.5 Hz, and a sixteenth of the work.
    public static let keptRate = 12.5

    /// - Parameters:
    ///   - sampleRate: what the samples arrive at.
    ///   - seconds: how much is kept.
    public init(sampleRate: Double = MotionRecordingFormat.sampleRate, seconds: Double = 200) {
        factor = max(1, Int((sampleRate / Self.keptRate).rounded()))
        rate = sampleRate / Double(factor)
        capacity = max(1, Int(seconds * rate))
        ring = [[Double]](repeating: [Double](repeating: 0, count: capacity), count: RepCounter.channelCount)
    }

    public func append(acceleration: MotionVector, gravity: MotionVector) {
        let values = [gravity.x, gravity.y, gravity.z, acceleration.x, acceleration.y, acceleration.z]
        guard values.allSatisfy(\.isFinite) else { return }
        lock.lock()
        defer { lock.unlock() }
        for channel in values.indices { sums[channel] += values[channel] }
        pending += 1
        guard pending >= factor else { return }
        for channel in values.indices {
            ring[channel][head] = sums[channel] / Double(pending)
            sums[channel] = 0
        }
        pending = 0
        head = (head + 1) % capacity
        filled = min(capacity, filled + 1)
    }

    /// The newest `seconds` of motion (less when not that much is kept), oldest first, one array per channel.
    public func latest(seconds: Double) -> [[Double]] {
        lock.lock()
        defer { lock.unlock() }
        let count = min(filled, max(0, Int(seconds * rate)))
        let start = (head - count + capacity) % capacity
        return ring.map { channel in (0..<count).map { channel[(start + $0) % capacity] } }
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        head = 0
        filled = 0
        pending = 0
        sums = [Double](repeating: 0, count: RepCounter.channelCount)
    }
}
