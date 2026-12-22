import Foundation
import Testing
@testable import GymWatchLink

/// Telling exercises apart by the wrist's motion, and learning how they move (owner, 2026-12-22). Made-up motion, as in
/// `RepCounterTests`: the owner's recordings stay out of the repo.
@Suite struct ExerciseRecognizerTests {
    /// A curl turns the wrist far; a row hardly at all but pulls; a raise is quick and in another plane.
    enum Kind: CaseIterable { case curl, row, raise }

    static func channels(_ kind: Kind, reps: Int, jitter: Double = 0, rest: Double = 12) -> [[Double]] {
        let base = MadeUpMotion.channels([.rest(rest), .reps(reps, period: kind == .raise ? 1.7 : 2.2 + jitter,
                                                             size: (kind == .row ? 0.15 : 0.8) + jitter), .rest(5)])
        switch kind {
        case .curl: return base
        case .row: return [base[2], base[0], base[1], base[3].map { $0 * 6 }, base[4], base[5]]
        case .raise: return [base[1], base[2], base[0], base[4], base[3].map { $0 * 3 }, base[5]]
        }
    }

    static func signature(_ kind: Kind, reps: Int = 10, jitter: Double = 0) throws -> MotionSignature {
        let channels = channels(kind, reps: reps, jitter: jitter)
        let group = try #require(RepCounter.lastSet(channels: channels, rate: MadeUpMotion.rate))
        return try #require(MotionSignature(channels: channels, rate: MadeUpMotion.rate, group: group))
    }

    let curl = UUID(), row = UUID(), raise = UUID()

    func known(_ kinds: [Kind] = Kind.allCases) throws -> [WatchExerciseMotion] {
        try kinds.map { kind in
            WatchExerciseMotion(id: kind == .curl ? curl : kind == .row ? row : raise,
                                signatures: [try Self.signature(kind), try Self.signature(kind, reps: 8, jitter: 0.05)])
        }
    }

    @Test func theSameExerciseIsCloseAndOthersAreFar() throws {
        let one = try Self.signature(.curl)
        #expect(one.values.count == MotionSignature.length)
        #expect(one.distance(to: one) == 0)
        #expect(one.distance(to: try Self.signature(.curl, reps: 7, jitter: 0.04)) < 0.5)
        #expect(one.distance(to: try Self.signature(.row)) > 1.5)
        #expect(one.distance(to: MotionSignature(values: [1, 2])) == .infinity)
    }

    @Test func aFewRepsAreEnough() throws {
        let four = try Self.signature(.curl, reps: 4)
        #expect(ExerciseRecognizer.decide(four, among: try known(), shown: row) == .open(curl))
    }

    @Test func theShownExerciseIsLeftAlone() throws {
        for (kind, id) in [(Kind.curl, curl), (.row, row), (.raise, raise)] {
            #expect(ExerciseRecognizer.decide(try Self.signature(kind, jitter: 0.03), among: try known(), shown: id) == .shown)
        }
    }

    @Test func anExerciseNothingIsKnownOfCantBeRuledOutSoItOnlyAsks() throws {
        // The row is shown but was never recorded: it may be the row that looks like a curl.
        let set = try Self.signature(.curl, jitter: 0.02)
        #expect(ExerciseRecognizer.decide(set, among: try known([.curl, .raise]), shown: row) == .ask(curl))
    }

    @Test func twoAlikeOrNoneCloseMeansUnsure() throws {
        let set = try Self.signature(.curl)
        let twin = WatchExerciseMotion(id: UUID(), signatures: [set])
        #expect(ExerciseRecognizer.decide(set, among: try known() + [twin], shown: row) == .unsure)
        #expect(ExerciseRecognizer.decide(set, among: try known([.row, .raise]), shown: raise) == .unsure)
        #expect(ExerciseRecognizer.decide(set, among: [], shown: raise) == .unsure)
    }

    @Test func aGroupOutsideItsStretchHasNoSignature() {
        let channels = Self.channels(.curl, reps: 5)
        #expect(MotionSignature(channels: channels, rate: MadeUpMotion.rate,
                                group: RepGroup(start: 5, end: 500, reps: 5, period: 2)) == nil)
        #expect(MotionSignature(channels: [], rate: MadeUpMotion.rate,
                                group: RepGroup(start: 0, end: 5, reps: 5, period: 2)) == nil)
    }

    @Test func itTravelsAsABareArray() throws {
        let motion = WatchExerciseMotion(id: curl, signatures: [MotionSignature(values: [1, -20])])
        let data = try JSONEncoder().encode(motion)
        #expect(String(decoding: data, as: UTF8.self).contains("[[1,-20]]"))
        #expect(try JSONDecoder().decode(WatchExerciseMotion.self, from: data) == motion)
    }

    // MARK: Learning

    /// A 50 Hz recording of the given sets, one after the other, and when each was logged.
    static func recording(_ sets: [(Kind, Int)], workoutId: UUID? = nil, source: String? = nil,
                          start: Date) -> (data: Data, logged: [Date]) {
        var samples: [MotionSample] = []
        var logged: [Date] = []
        for (kind, reps) in sets {
            let channels = channels(kind, reps: reps)
            for index in channels[0].indices {
                for part in 0..<4 {
                    let at = Double(samples.count) / 50
                    _ = part
                    samples.append(MotionSample(
                        time: at, acceleration: MotionVector(x: channels[3][index], y: channels[4][index], z: channels[5][index]),
                        gravity: MotionVector(x: channels[0][index], y: channels[1][index], z: channels[2][index]),
                        rotation: .zero))
                }
            }
            logged.append(start.addingTimeInterval(Double(samples.count) / 50))
        }
        let header = MotionRecordingHeader(workoutId: workoutId, startedAt: start, source: source)
        var data = (try? MotionRecordingCodec.encode(header: header)) ?? Data()
        data.append(MotionRecordingCodec.encode(samples))
        return (data, logged)
    }

    let start = Date(timeIntervalSince1970: 1_790_000_000)

    func workout(_ sets: [(String, Int)], logged: [Date]) -> MotionLearning.Workout {
        MotionLearning.Workout(id: UUID(), start: start, end: logged.last ?? start,
                               sets: zip(sets, logged).map { .init(exerciseId: $0.0, reps: $0.1, completedAt: $1) })
    }

    @Test func learnsWhatTheWatchWouldSee() throws {
        let (data, logged) = Self.recording([(.curl, 10), (.row, 9), (.raise, 12)], start: start)
        var library = MotionSignatureLibrary()
        library.learn(file: "a.fnmo", data: data, workouts: [workout([("c", 10), ("r", 9), ("l", 12)], logged: logged)],
                      now: start)
        #expect(library.contains("a.fnmo"))
        for (id, kind) in [("c", Kind.curl), ("r", .row), ("l", .raise)] {
            let learned = try #require(library.signatures(for: id).first)
            #expect(learned.distance(to: try Self.signature(kind)) < 0.4, "\(id)")
        }
        #expect(library.signatures(for: "unknown").isEmpty)
    }

    @Test func aSetWhoseRepsWereNotSeenTeachesNothing() {
        let (data, logged) = Self.recording([(.curl, 10), (.curl, 6)], start: start)
        var library = MotionSignatureLibrary()
        // Logged as 15 though 10 were seen, and as 3 (too few to count).
        library.learn(file: "a", data: data, workouts: [workout([("c", 15), ("c", 3)], logged: logged)], now: start)
        #expect(library.contains("a"))
        #expect(library.signatures(for: "c").isEmpty)
    }

    @Test func aRecordingWaitsForItsWorkoutAFewDays() {
        let (data, _) = Self.recording([(.curl, 6)], start: start)
        var library = MotionSignatureLibrary()
        library.learn(file: "a", data: data, workouts: [], now: start.addingTimeInterval(3_600))
        #expect(!library.contains("a")) // looked at again
        library.learn(file: "a", data: data, workouts: [], now: start.addingTimeInterval(4 * 24 * 3_600))
        #expect(library.contains("a"))
    }

    @Test func whatIsNoWristRecordingIsSkippedForGood() {
        let (data, logged) = Self.recording([(.curl, 10)], source: MotionRecordingHeader.airPodsSource, start: start)
        var library = MotionSignatureLibrary()
        library.learn(file: "head", data: data, workouts: [workout([("c", 10)], logged: logged)], now: start)
        library.learn(file: "broken", data: Data("no".utf8), workouts: [], now: start)
        #expect(library.contains("head") && library.contains("broken"))
        #expect(library.signatures(for: "c").isEmpty)
    }

    @Test func theNewestSetsOfAnExerciseAreSent() {
        let sets = (0..<9).map { LearnedMotion(exerciseId: "c", at: start.addingTimeInterval(Double($0)),
                                               signature: MotionSignature(values: [$0])) }
        let library = MotionSignatureLibrary(recordings: ["a": Array(sets[0..<5]), "b": Array(sets[5...])])
        #expect(library.signatures(for: "c").map(\.values) == [[8], [7], [6], [5], [4], [3]])
    }
}

/// What the watch does with it, and the window's arrows (owner, 2026-12-22).
@MainActor
@Suite struct WatchExerciseChangeTests {
    final class Clock { var now = Date(timeIntervalSince1970: 1_790_000_000) }

    let clock = Clock()
    let sender = FakeSender()
    let workoutId = UUID()
    let ids = [UUID(), UUID(), UUID(), UUID()]
    let sets = [UUID(), UUID(), UUID(), UUID()]
    static let kinds: [ExerciseRecognizerTests.Kind?] = [.curl, .row, .raise, nil]
    static let names = ["Curl", "Row", "Raise", "Plank"]

    func makeModel() -> WatchWorkoutModel { WatchWorkoutModel(sender: sender, now: { [clock] in clock.now }) }

    /// `shown`'s next set; exercise 2 (Raise) can be done with.
    func state(shown: Int, done: [Int] = [0, 0, 0, 0], motions: Bool = true, canLog: Bool = true) throws -> WatchState {
        let next = WatchNextSet(entryId: ids[shown], setId: sets[shown], exerciseName: Self.names[shown], setLabel: "Set 1/3",
                                setDetail: "", canLog: canLog, weight: Double(10 * (shown + 1)), reps: 12,
                                grid: WatchLoadGrid(unit: .kg, step: 2.5, offset: 0))
        let known = try Self.kinds.enumerated().compactMap { index, kind in
            try kind.map { WatchExerciseMotion(id: ids[index], signatures: [try ExerciseRecognizerTests.signature($0)]) }
        }
        let workout = WatchWorkout(id: workoutId, name: "T", startedAt: Date(timeIntervalSince1970: 1_789_999_000),
                                   pausedSeconds: 0, pausedAt: nil, next: next, status: "", rest: nil, hasPrevious: true,
                                   hasNext: true, watchRecordsHealth: false,
                                   exercises: ids.indices.map { WatchExerciseRow(id: ids[$0], name: Self.names[$0],
                                                                                 doneSets: done[$0], totalSets: 3) },
                                   shownEntryId: ids[shown], motions: motions ? known : nil)
        return WatchState(sentAt: clock.now, workout: workout, lastEnded: nil, today: nil, healthEnabled: true)
    }

    var shows: [UUID] {
        sender.actions.compactMap { if case .showEntry(_, let id) = $0 { id } else { nil } }
    }

    @Test func aSetOfAnotherExerciseOpensItOnce() throws {
        let model = makeModel()
        model.receive(try state(shown: 1))
        let curl = try ExerciseRecognizerTests.signature(.curl, reps: 5)
        #expect(model.considerMotion(curl, for: sets[1]))
        #expect(shows == [ids[0]])
        #expect(!model.considerMotion(curl, for: sets[1])) // on its way
        clock.now += 1
        model.receive(try state(shown: 0))
        #expect(model.recognition == .opened(entryId: ids[0], from: ids[1]))
        #expect(model.recognizedName == "Curl")
        // Wrong after all: back, and no more opening in this set.
        model.undoOpened()
        #expect(shows == [ids[0], ids[1]])
        clock.now += 1
        model.receive(try state(shown: 1))
        #expect(model.recognition == nil)
        #expect(!model.considerMotion(curl, for: sets[1]))
        #expect(shows.count == 2)
        // The next set is looked at again.
        clock.now += 60
        model.receive(try state(shown: 1, done: [0, 1, 0, 0]))
        #expect(model.considerMotion(curl, for: sets[1]))
    }

    @Test func theShownExerciseFinishedOnesAndUnknownMotionOpenNothing() throws {
        let model = makeModel()
        model.receive(try state(shown: 0, done: [0, 0, 3, 0]))
        #expect(!model.considerMotion(try ExerciseRecognizerTests.signature(.curl), for: sets[0]))
        #expect(!model.considerMotion(try ExerciseRecognizerTests.signature(.raise), for: sets[0])) // all its sets done
        #expect(!model.considerMotion(try ExerciseRecognizerTests.signature(.row), for: UUID())) // not the shown set
        clock.now += 1
        model.receive(try state(shown: 0, motions: false)) // an older phone
        #expect(!model.considerMotion(try ExerciseRecognizerTests.signature(.row), for: sets[0]))
        #expect(shows.isEmpty && model.recognition == nil)
    }

    @Test func outOfThePhonesReachNothingOpens() throws {
        let model = makeModel()
        model.receive(try state(shown: 1))
        sender.isReachable = false
        #expect(!model.considerMotion(try ExerciseRecognizerTests.signature(.curl), for: sets[1]))
        #expect(!model.isChangingExercise && model.recognition == nil)
        model.changeExercise(.next)
        #expect(!model.isChangingExercise)
        #expect(model.notice == WatchWorkoutModel.openPhoneNotice)
        #expect(shows.isEmpty)
    }

    @Test func lessSureItAsks() throws {
        // The plank (never recorded) is shown: a curl can only be asked about.
        let model = makeModel()
        model.receive(try state(shown: 3))
        let curl = try ExerciseRecognizerTests.signature(.curl)
        #expect(!model.considerMotion(curl, for: sets[3]))
        #expect(model.recognition == .suggested(entryId: ids[0]))
        #expect(shows.isEmpty)
        model.declineSuggestion()
        #expect(model.recognition == nil)
        model.considerMotion(curl, for: sets[3])
        #expect(model.recognition == nil) // not asked twice
    }

    @Test func yesBringsTheCountedRepsAlong() throws {
        let model = makeModel()
        model.receive(try state(shown: 3))
        model.considerMotion(try ExerciseRecognizerTests.signature(.curl), for: sets[3])
        model.setCountedReps(9, for: sets[3], lastRepAt: clock.now.addingTimeInterval(-5))
        #expect(model.confirmingSetId == sets[3])
        model.acceptSuggestion()
        #expect(shows == [ids[0]])
        clock.now += 1
        model.receive(try state(shown: 0))
        #expect(model.reps == 9 && model.showsCountedReps)
        #expect(model.weight == 10) // the curl's own
        #expect(model.confirmingSetId == sets[0] && model.movedToSetId == sets[0])
        model.logSet()
        #expect(sender.logs == [.logSet(workoutId: workoutId, entryId: ids[0], setId: sets[0], weight: 10, unit: .kg, reps: 9)])
    }

    @Test func theArrowsGoThroughTheExercisesWithSetsLeft() throws {
        let model = makeModel()
        model.receive(try state(shown: 0, done: [1, 0, 3, 0]))
        #expect(model.canChangeExercise)
        model.setCountedReps(8, for: sets[0], lastRepAt: clock.now.addingTimeInterval(-5))
        model.stepReps(by: 1) // corrected to 9 before noticing it was another exercise
        model.stepWeight(by: 2)
        model.changeExercise(.next)
        #expect(model.windowExerciseName == "Row") // at once
        #expect(model.isChangingExercise)
        model.logSet() // not onto the exercise still shown
        #expect(sender.logs.isEmpty)
        model.changeExercise(.next) // past the finished one
        #expect(model.windowExerciseName == "Plank")
        model.changeExercise(.next) // round
        #expect(model.windowExerciseName == "Curl")
        model.changeExercise(.previous)
        model.changeExercise(.previous)
        #expect(shows == [ids[1], ids[3], ids[0], ids[3], ids[1]])
        clock.now += 1
        model.receive(try state(shown: 3, done: [1, 0, 3, 0])) // one on the way: not there yet
        #expect(model.isChangingExercise)
        model.receive(try state(shown: 1, done: [1, 0, 3, 0]))
        #expect(!model.isChangingExercise)
        #expect(model.windowExerciseName == "Row")
        #expect(model.reps == 9)
        #expect(model.weight == 20) // the row's own weight
        #expect(model.confirmingSetId == sets[1] && model.movedToSetId == sets[1])
        // The owner's choice: the motion doesn't change it any more, and the same reps don't ask again.
        #expect(!model.considerMotion(try ExerciseRecognizerTests.signature(.curl), for: sets[1]))
        model.logSet()
        #expect(sender.logs == [.logSet(workoutId: workoutId, entryId: ids[1], setId: sets[1], weight: 20, unit: .kg, reps: 9)])
    }

    @Test func aTimedExerciseTakesNoReps() throws {
        let model = makeModel()
        model.receive(try state(shown: 0))
        model.setCountedReps(8, for: sets[0], lastRepAt: clock.now.addingTimeInterval(-5))
        model.changeExercise(.previous)
        clock.now += 1
        model.receive(try state(shown: 3, canLog: false))
        #expect(!model.isChangingExercise)
        #expect(model.countedReps == nil && model.confirmingSetId == nil && model.movedToSetId == nil)
    }

    @Test func oneExerciseLeftHasNoArrows() throws {
        let model = makeModel()
        model.receive(try state(shown: 0, done: [1, 3, 3, 3]))
        #expect(!model.canChangeExercise)
        model.changeExercise(.next)
        #expect(shows.isEmpty)
    }

    @Test func aPhoneThatDoesntAnswerGivesTheButtonsBack() async throws {
        let model = WatchWorkoutModel(sender: sender, now: { [clock] in clock.now }, sleep: { _ in })
        model.receive(try state(shown: 0))
        model.changeExercise(.next)
        #expect(model.isChangingExercise)
        for _ in 0..<50 where model.isChangingExercise { await Task.yield() }
        #expect(!model.isChangingExercise)
        #expect(model.windowExerciseName == "Curl")
    }

    @Test func anExercisePickedOnThePhoneStands() throws {
        let model = makeModel()
        model.receive(try state(shown: 0))
        clock.now += 60
        model.receive(try state(shown: 1)) // well after the last set: the owner's pick, not the phone moving on
        #expect(!model.considerMotion(try ExerciseRecognizerTests.signature(.curl), for: sets[1]))
        #expect(shows.isEmpty)
    }

    @Test func thePickInTheListStands() throws {
        let model = makeModel()
        model.receive(try state(shown: 0))
        model.show(entryId: ids[1])
        clock.now += 1
        model.receive(try state(shown: 1))
        #expect(!model.considerMotion(try ExerciseRecognizerTests.signature(.curl), for: sets[1]))
        #expect(shows == [ids[1]])
    }
}
