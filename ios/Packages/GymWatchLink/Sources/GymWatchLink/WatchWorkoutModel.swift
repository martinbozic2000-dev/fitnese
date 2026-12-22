import Foundation
import Observation

/// Sends commands to the phone: `WatchConnectivityLink` on the watch, a fake in tests.
@MainActor
public protocol WatchCommandSending: AnyObject {
    var isReachable: Bool { get }
    /// Sends now when the phone is reachable, otherwise queues it for later delivery — unless `reachableOnly`, then
    /// nothing is sent. Returns whether it was sent or queued.
    @discardableResult
    func send(_ command: WatchCommand, reachableOnly: Bool) -> Bool
}

/// What the watch shows and what its buttons do. The phone owns the workout: every action is a command naming the
/// workout, set or rest it was made for, and the screen changes when the phone's next state arrives.
@MainActor
@Observable
public final class WatchWorkoutModel {
    public static let extraRest: TimeInterval = 30
    /// A Log set the phone hasn't answered within this long may be tapped again.
    public static let pendingTimeout: TimeInterval = 5
    public static let openPhoneNotice = "Odpri Fitnese na iPhonu"

    /// A double tap (thumb and index finger pinched twice) may not log a set sooner than this after the one before.
    public static let doubleTapGap: TimeInterval = 20

    public private(set) var state: WatchState?
    /// When this watch last sent a Log set.
    public private(set) var lastLogSentAt: Date?
    /// A one-line message for the user (e.g. the phone isn't reachable), nil when there's nothing to say.
    public private(set) var notice: String?
    /// Crown edits of the shown set, dropped when another set is shown.
    private var edit: (setId: UUID, weight: Double?, reps: Int?)?
    /// The reps the watch counted for the shown set (`RepCounter`), dropped when another set is shown.
    private var counted: (setId: UUID, reps: Int)?
    /// The set whose counted reps wait in their own window to be confirmed (owner, 2026-12-10): the watch found a
    /// set's reps and they have stopped. Nil when no window is asked for.
    public private(set) var confirmingSetId: UUID?
    /// When the shown set's window was last closed: it opens again only for reps done after that.
    private var closedConfirmation: (setId: UUID, at: Date)?
    /// When the done sets last grew, as far as this watch saw (a set logged on the phone with no rest after it).
    private var doneSetsGrewAt: Date?
    /// The set this watch last told the phone its count of (`reportCount`), so each set is reported once.
    private var countReportedFor: UUID?
    private var pending: (setId: UUID, since: Date)?
    /// What the watch made of the motion since the last logged set (`considerMotion`), nil when it has nothing to say.
    public private(set) var recognition: Recognition?
    /// The stretch (`countingSince`) whose exercise is settled: opened by the watch, or picked by the owner. The
    /// watch opens and asks nothing more in it.
    private var settledSince: Date?
    /// The exercise this watch asked the phone to show together with the set just done, until the phone shows it.
    private var move: Move?
    /// The set an exercise change brought up: the open window stays open for it.
    public private(set) var movedToSetId: UUID?
    @ObservationIgnored private var moveExpiry: Task<Void, Never>?
    /// Clears `pending` once `pendingTimeout` passes without an answer, so the screen stops showing "Logging…" by
    /// itself (`isLogging` alone depends on the time, which nothing observes).
    @ObservationIgnored private(set) var pendingExpiry: Task<Void, Never>?
    /// The last entry a next set belonged to (Add set once every set of it is done).
    private var lastEntryId: UUID?
    /// The rest whose end already buzzed (`startedAt`).
    private var buzzedRest: Date?

    @ObservationIgnored private let sender: WatchCommandSending
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: @MainActor (TimeInterval) async throws -> Void

    /// `sleep` waits that many seconds (injected by tests to fire the "Logging…" timeout on demand).
    public init(sender: WatchCommandSending, now: @escaping () -> Date = Date.init,
                sleep: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.sender = sender
        self.now = now
        self.sleep = sleep
    }

    // MARK: State

    public var workout: WatchWorkout? { state?.workout }
    public var next: WatchNextSet? { workout?.next }

    /// A newer state from the phone (an older one — out-of-order delivery — is ignored). Returns whether it was taken.
    @discardableResult
    public func receive(_ newState: WatchState) -> Bool {
        if let state, newState.sentAt < state.sentAt { return false }
        if let entryId = newState.workout?.next?.entryId { lastEntryId = entryId }
        if newState.workout == nil {
            lastEntryId = nil
            lastLogSentAt = nil
            doneSetsGrewAt = nil
            countReportedFor = nil
            settledSince = nil
            recognition = nil
            endMove()
        } else if let before = state?.workout?.doneSetCount, let after = newState.workout?.doneSetCount,
                  state?.workout?.id == newState.workout?.id, after > before {
            doneSetsGrewAt = now()
            recognition = nil
            // The shown set got done without this watch's Log set (logged on the phone): what the watch had
            // counted for it by then still goes to the phone.
            if let workout, let shown = workout.next, shown.canLog, shown.setId != newState.workout?.next?.setId {
                reportCount(workoutId: workout.id, set: shown, onWatch: false)
            }
        }
        let shownBefore = shownEntryId
        let sameSets = state?.workout?.id == newState.workout?.id
            && state?.workout?.doneSetCount == newState.workout?.doneSetCount
        state = newState
        if sameSets, move == nil, let shownBefore, let shown = shownEntryId, shown != shownBefore {
            pickedOnPhone()
        }
        let arrived = finishMove()
        if let edit, edit.setId != newState.workout?.next?.setId { self.edit = nil }
        if let counted, counted.setId != newState.workout?.next?.setId { self.counted = nil }
        if let confirmingSetId, confirmingSetId != newState.workout?.next?.setId { self.confirmingSetId = nil }
        if !arrived, move == nil, let movedToSetId, movedToSetId != newState.workout?.next?.setId {
            self.movedToSetId = nil
        }
        if let closed = closedConfirmation, closed.setId != newState.workout?.next?.setId { closedConfirmation = nil }
        // Any answer from the phone ends the wait: the set was logged (another set is shown) or the tap didn't apply
        // (the phone sends its state back). A repeated tap is harmless — the phone ignores a set that isn't next.
        clearPending()
        if newState.workout != nil { notice = nil }
        return true
    }

    /// The weight Log set would send, in the set's unit.
    public var weight: Double? {
        guard let next else { return nil }
        return edit?.setId == next.setId ? edit?.weight ?? next.weight : next.weight
    }

    /// The reps Log set would send: the owner's own change, else what the watch counted, else the planned ones.
    public var reps: Int? {
        guard let next else { return nil }
        if edit?.setId == next.setId, let reps = edit?.reps { return reps }
        return countedReps ?? next.reps
    }

    // MARK: Counted reps

    /// The longest stretch of motion a set is looked for in, and the shortest worth looking at, seconds.
    public static let countingWindow: TimeInterval = 180
    public static let countingMinimum: TimeInterval = 10
    /// How often the watch counts while a workout runs, seconds.
    public static let countingInterval: TimeInterval = 3
    /// Counted reps outside this are not offered.
    public static let countedRepsRange = 1...100

    /// The reps counted for the shown set, nil when none were (then the planned ones show).
    public var countedReps: Int? {
        guard let next, let counted, counted.setId == next.setId else { return nil }
        return counted.reps
    }

    /// Whether the reps on screen are the counted ones (the owner hasn't changed them).
    public var showsCountedReps: Bool {
        guard let next, countedReps != nil else { return false }
        return !(edit?.setId == next.setId && edit?.reps != nil)
    }

    /// What the watch counted since the last logged set, for `setId` (ignored unless that is still the shown set).
    /// Nil: nothing counted (yet), the planned reps show again — unless the count is waiting to be confirmed, then it
    /// stays (the set's motion has only slid out of the stretch that is counted).
    /// - Parameter lastRepAt: when the last counted rep was, once the reps have stopped (`repsHaveStopped`); nil
    ///   while the set may still go on. With it the count asks to be confirmed (`confirmingSetId`).
    public func setCountedReps(_ reps: Int?, for setId: UUID, lastRepAt: Date? = nil) {
        guard let next, next.setId == setId, next.canLog else { return }
        if let reps, Self.countedRepsRange.contains(reps) {
            if counted?.setId != setId || counted?.reps != reps { counted = (setId, reps) }
            if let lastRepAt { askToConfirm(setId, lastRepAt: lastRepAt) }
        } else if counted != nil, confirmingSetId != setId {
            counted = nil
        }
    }

    // MARK: Confirming the counted reps

    /// The reps count as stopped once this long has passed since the last one, or `stoppedPeriods` of the set's own
    /// pace when that is longer (a slow rep takes over four seconds: the window must not open between two of them).
    public static let stoppedQuiet: TimeInterval = 4
    public static let stoppedPeriods = 1.8

    /// Whether a set's reps have stopped: `quiet` seconds since the last one, at `period` seconds a rep.
    public static func repsHaveStopped(quiet: TimeInterval, period: TimeInterval) -> Bool {
        quiet >= max(stoppedQuiet, stoppedPeriods * period)
    }

    /// Opens the window once per run of reps: not while it is open or the set is being logged, and after it was
    /// closed only for reps done since (closed without confirming means "not now" or "that was no set").
    private func askToConfirm(_ setId: UUID, lastRepAt: Date) {
        guard confirmingSetId != setId, !isLogging else { return }
        if let closed = closedConfirmation, closed.setId == setId, lastRepAt <= closed.at { return }
        confirmingSetId = setId
    }

    /// The shown set's window closed — confirmed, or put away (the set's editor opened by hand counts too).
    public func closeConfirmation() {
        confirmingSetId = nil
        guard let setId = next?.setId else { return }
        closedConfirmation = (setId, now())
    }

    // MARK: Which exercise

    public enum Recognition: Sendable, Equatable {
        /// Probably this one, not the one shown: the owner is asked.
        case suggested(entryId: UUID)
        /// Surely this one: opened by itself; `from` was shown before.
        case opened(entryId: UUID, from: UUID)
    }

    private struct Move {
        let entryId: UUID
        /// The reps the owner had set, and those the watch had counted, for the set just done: they go along.
        let editedReps: Int?
        let countedReps: Int?
        let confirming: Bool
        let since: Date
    }

    /// An exercise picked on the phone this soon after the last set may be the phone moving on by itself.
    static let phoneMovesOnWithin: TimeInterval = 10

    /// The motion of the set being done, for `setId` (ignored unless that is still the shown set). Opens the exercise
    /// it surely is, or suggests the one it probably is; never one with all its sets done, never again once the
    /// stretch is settled. Returns whether it opened one.
    @discardableResult
    public func considerMotion(_ signature: MotionSignature, for setId: UUID) -> Bool {
        guard let workout, let next, next.setId == setId, next.canLog, move == nil, !isLogging,
              let motions = workout.motions, let shown = shownEntryId, let since = countingSince,
              settledSince != since else { return false }
        func canOpen(_ id: UUID) -> Bool { workout.exercises?.contains { $0.id == id && !$0.isDone } ?? false }
        switch ExerciseRecognizer.decide(signature, among: motions, shown: shown) {
        case .open(let id) where canOpen(id):
            guard startMove(to: id) else { return false }
            settledSince = since
            recognition = .opened(entryId: id, from: shown)
            return true
        case .ask(let id) where canOpen(id):
            if recognition != .suggested(entryId: id) { recognition = .suggested(entryId: id) }
        case .shown:
            if case .suggested = recognition { recognition = nil }
        default:
            break
        }
        return false
    }

    /// The exercise asked about or opened, for the row that says so.
    public var recognizedName: String? {
        let id: UUID? = switch recognition {
        case .suggested(let id): id
        case .opened(let id, _): id
        case nil: nil
        }
        return id.flatMap(exerciseName(of:))
    }

    /// "Da": shows the suggested exercise, with the set just done.
    public func acceptSuggestion() {
        guard case .suggested(let id) = recognition else { return }
        pick(id)
    }

    /// "Ne": the exercise shown is the right one.
    public func declineSuggestion() { settle() }

    /// "Ni ta vaja": back to the exercise shown before the watch opened another one.
    public func undoOpened() {
        guard case .opened(_, let from) = recognition else { return }
        pick(from)
    }

    /// The exercises the window's arrows go through: the workout's order, only those with a set left.
    private var openExercises: [WatchExerciseRow] {
        let shown = move?.entryId ?? shownEntryId
        return (workout?.exercises ?? []).filter { !$0.isDone || $0.id == shown }
    }

    /// Whether the window offers its arrows.
    public var canChangeExercise: Bool { openExercises.count > 1 }

    /// ‹ / › beside the exercise in the set's window (owner, 2026-12-22): the set just done was another exercise's.
    /// Goes round at the ends; the reps go along, the weight is the other exercise's own.
    public func changeExercise(_ direction: WatchDirection) {
        let rows = openExercises
        guard rows.count > 1, let shown = move?.entryId ?? shownEntryId,
              let index = rows.firstIndex(where: { $0.id == shown }) else { return }
        pick(rows[(index + (direction == .next ? 1 : rows.count - 1)) % rows.count].id)
    }

    /// Waiting for the phone to show the picked exercise.
    public var isChangingExercise: Bool { move != nil }

    /// The exercise the window names: the picked one right away, before the phone has answered.
    public var windowExerciseName: String? {
        move.flatMap { exerciseName(of: $0.entryId) } ?? next?.exerciseName
    }

    private func exerciseName(of id: UUID) -> String? { workout?.exercises?.first { $0.id == id }?.name }

    private func pick(_ id: UUID) {
        guard startMove(to: id) else {
            notice = Self.openPhoneNotice
            return
        }
        notice = nil
        settle()
    }

    private func settle() {
        settledSince = countingSince
        recognition = nil
    }

    private func pickedOnPhone() {
        guard let since = countingSince, now().timeIntervalSince(since) > Self.phoneMovesOnWithin else { return }
        settle()
    }

    /// Asks the phone, only if it is in reach, to show `id`; the set just done goes along when it does.
    private func startMove(to id: UUID) -> Bool {
        guard let workout, id != move?.entryId ?? shownEntryId, !isLogging,
              send(.showEntry(workoutId: workout.id, entryId: id), reachableOnly: true) else { return false }
        let edited = edit?.setId == next?.setId ? edit?.reps : nil
        let since = now()
        move = Move(entryId: id, editedReps: move?.editedReps ?? edited, countedReps: move?.countedReps ?? countedReps,
                    confirming: move?.confirming ?? (confirmingSetId != nil), since: since)
        moveExpiry?.cancel()
        moveExpiry = Task { [weak self, sleep] in
            do { try await sleep(Self.pendingTimeout) } catch { return }
            guard let self, !Task.isCancelled, self.move?.since == since else { return }
            self.endMove()
        }
        return true
    }

    /// The phone shows the picked exercise: its next set takes the reps over. Returns whether it did.
    private func finishMove() -> Bool {
        guard let move, let next, next.entryId == move.entryId else { return false }
        endMove()
        guard next.canLog else { return false }
        movedToSetId = next.setId
        counted = move.countedReps.map { (next.setId, $0) }
        edit = move.editedReps.map { (next.setId, nil, $0) }
        confirmingSetId = move.confirming ? next.setId : nil
        return true
    }

    private func endMove() {
        move = nil
        moveExpiry?.cancel()
        moveExpiry = nil
    }

    /// When the set before the shown one was logged: the motion since then is the shown set's. The rest starts with
    /// a logged set; without one (skipped, or none yet) it is this watch's own last log, the last time the done sets
    /// grew, or the workout's start.
    public var countingSince: Date? {
        guard let workout else { return nil }
        return ([workout.rest?.startedAt, lastLogSentAt, doneSetsGrewAt].compactMap { $0 } + [workout.startedAt]).max()
    }

    /// How many seconds of motion to count the shown set in, nil when there is nothing to count: no set to log on
    /// the watch, the workout paused, or the last set logged only a moment ago.
    public func countingSeconds(at date: Date) -> TimeInterval? {
        guard let workout, workout.pausedAt == nil, let next, next.canLog, let since = countingSince else { return nil }
        let seconds = min(Self.countingWindow, date.timeIntervalSince(since))
        return seconds >= Self.countingMinimum ? seconds : nil
    }

    public var isLogging: Bool {
        guard let pending, pending.setId == next?.setId else { return false }
        return now().timeIntervalSince(pending.since) < Self.pendingTimeout
    }

    public func stepWeight(by steps: Int) {
        guard let next, let weight else { return }
        let stepped = CrownStepper.weight(weight, steppedBy: steps, grid: next.grid)
        edit = (next.setId, stepped, edit?.setId == next.setId ? edit?.reps : nil)
    }

    public func stepReps(by steps: Int) {
        guard let next, let reps else { return }
        let stepped = CrownStepper.reps(reps, steppedBy: steps)
        edit = (next.setId, edit?.setId == next.setId ? edit?.weight : nil, stepped)
    }

    // MARK: Actions

    public func logSet() {
        // Not while another exercise is on its way: the set would go to the one still shown.
        guard let workout, let next, next.canLog, let weight, let reps, !isLogging, !isChangingExercise else { return }
        let sent = send(.logSet(workoutId: workout.id, entryId: next.entryId, setId: next.setId, weight: weight,
                                unit: next.grid.unit, reps: reps))
        if sent {
            lastLogSentAt = now()
            startPending(setId: next.setId)
            // Logged: its reps don't ask to be confirmed again, whatever the phone answers.
            confirmingSetId = nil
            closedConfirmation = (next.setId, now())
            reportCount(workoutId: workout.id, set: next, onWatch: true)
        }
    }

    /// Tells the phone what the watch counted for `set` (nil: nothing) next to its planned reps, once per set. The
    /// phone keeps it for the motion export: next to the logged reps it shows where the owner corrected the count,
    /// which is what the counter is tuned on (owner, 2026-12-10).
    private func reportCount(workoutId: UUID, set: WatchNextSet, onWatch: Bool) {
        guard countReportedFor != set.setId else { return }
        let reps = counted?.setId == set.setId ? counted?.reps : nil
        if send(.repCount(workoutId: workoutId, setId: set.setId, counted: reps, planned: set.reps, onWatch: onWatch)) {
            countReportedFor = set.setId
        }
    }

    // MARK: Double tap

    /// When a double tap may log the next set again; nil when nothing holds it back.
    ///
    /// The gesture logs a set without a look at the screen, and it can fire by accident (Apple: "some activities
    /// might evoke the gesture when you don't mean to"). An accidental one during the rest would log the set that
    /// hasn't been done yet, with its planned reps. So it is off while the rest counts down (hands are free then:
    /// bottle, phone, pins) and for `doubleTapGap` after any set; it works once the rest is over or skipped, which
    /// is when a set gets finished. A set finished before its rest ran out is confirmed with a tap.
    public var doubleTapArmsAt: Date? {
        let lastSet = [lastLogSentAt, workout?.rest?.startedAt].compactMap { $0 }.max()
        return [lastSet?.addingTimeInterval(Self.doubleTapGap), workout?.rest?.endsAt].compactMap { $0 }.max()
    }

    /// Whether a double tap would log the next set now.
    public func isDoubleTapArmed(at date: Date) -> Bool {
        guard let next, next.canLog, !isLogging, !isChangingExercise else { return false }
        guard let armsAt = doubleTapArmsAt else { return true }
        return date >= armsAt
    }

    public func addRest() {
        guard let workout, let rest = runningRest else { return }
        send(.extendRest(workoutId: workout.id, entryId: next?.entryId, restStartedAt: rest.startedAt,
                         seconds: Self.extraRest))
    }

    public func skipRest() {
        guard let workout, let rest = runningRest else { return }
        send(.skipRest(workoutId: workout.id, entryId: next?.entryId, restStartedAt: rest.startedAt))
    }

    public func canShow(_ direction: WatchDirection) -> Bool {
        guard let workout, workout.next != nil else { return false }
        return direction == .next ? workout.hasNext : workout.hasPrevious
    }

    public func show(_ direction: WatchDirection) {
        guard let workout, let next, canShow(direction) else { return }
        send(.showExercise(workoutId: workout.id, fromEntryId: next.entryId, direction: direction))
    }

    /// One more set for the exercise the watch shows.
    public func addSet() {
        guard let workout, let entryId = shownEntryId else { return }
        send(.addSet(workoutId: workout.id, entryId: entryId))
    }

    /// The entry the watch shows: the one the phone says it shows, else the next set's, else (every set done) the
    /// last one the phone named.
    public var shownEntryId: UUID? { workout?.shownEntryId ?? next?.entryId ?? lastEntryId }

    /// Shows another exercise of the workout (a tap in the list).
    public func show(entryId: UUID) {
        guard let workout, entryId != shownEntryId else { return }
        settle() // the owner's own choice stands
        send(.showEntry(workoutId: workout.id, entryId: entryId))
    }

    public func togglePause() {
        guard let workout else { return }
        send(.togglePause(workoutId: workout.id))
    }

    /// Ends the workout on the phone (done sets saved, undone dropped).
    public func finish() {
        guard let workout else { return }
        send(.finish(workoutId: workout.id))
    }

    /// Starts one of the owner's routines; needs the phone right now (nothing is queued).
    public func start(routineId: UUID) {
        guard sender.isReachable, send(.startRoutine(routineId: routineId), reachableOnly: true) else {
            notice = Self.openPhoneNotice
            return
        }
        notice = nil
    }

    /// Asks the phone to start today's workout; needs the phone right now (nothing is queued).
    public func startToday() {
        guard sender.isReachable, send(.startToday, reachableOnly: true) else {
            notice = Self.openPhoneNotice
            return
        }
        notice = nil
    }

    public func requestState() {
        send(.requestState, reachableOnly: true)
    }

    public func sendHealthClaim(workoutId: UUID) {
        send(.healthClaim(workoutId: workoutId))
    }

    /// The heart rate goes to the phone at most every `heartRateInterval` (an unchanged one every three), while a
    /// workout runs and the phone is in reach (an old reading queued for later is worth nothing).
    public static let heartRateInterval: TimeInterval = 5
    @ObservationIgnored private var lastHeartRateSent: (bpm: Int, at: Date)?

    /// The watch's heart rate now, for the phone's rest row.
    public func heartRateMeasured(_ bpm: Double) {
        guard let workoutId = workout?.id, bpm.isFinite else { return }
        let rounded = Int(bpm.rounded())
        let date = now()
        if let last = lastHeartRateSent {
            let age = date.timeIntervalSince(last.at)
            // An unchanged reading is still re-sent now and then, so the phone knows it's current.
            if age < Self.heartRateInterval || (last.bpm == rounded && age < Self.heartRateInterval * 3) { return }
        }
        if send(.heartRate(workoutId: workoutId, bpm: rounded), reachableOnly: true) {
            lastHeartRateSent = (rounded, date)
        }
    }

    public func sendHealthRecorded(workoutId: UUID, averageHeartRate: Double?, maxHeartRate: Double?) {
        send(.healthRecorded(workoutId: workoutId, averageHeartRate: averageHeartRate, maxHeartRate: maxHeartRate))
    }

    public func clearNotice() { notice = nil }

    // MARK: Clocks

    /// The phone's rest, also once it has run out: it keeps counting as overtime until the next set or Skip.
    public var runningRest: WatchRest? {
        workout?.rest
    }

    public func restRemaining(at date: Date) -> TimeInterval? {
        guard let rest = workout?.rest, rest.endsAt > date else { return nil }
        return rest.endsAt.timeIntervalSince(date)
    }

    /// True once per rest, the first time it's asked at or after the rest's end (plays the haptic). A rest the phone
    /// skipped or extended is no longer the state's rest, so it never buzzes early.
    public func takeRestFinished(at date: Date) -> Bool {
        guard let rest = workout?.rest, date >= rest.endsAt, buzzedRest != rest.startedAt else { return false }
        buzzedRest = rest.startedAt
        return true
    }

    /// Active workout time (pauses excluded), frozen while paused.
    public func elapsed(at date: Date) -> TimeInterval? {
        guard let workout else { return nil }
        let end = workout.pausedAt ?? date
        return max(0, end.timeIntervalSince(workout.startedAt) - workout.pausedSeconds)
    }

    // MARK: Private

    private func startPending(setId: UUID) {
        let since = now()
        pending = (setId, since)
        pendingExpiry?.cancel()
        pendingExpiry = Task { [weak self, sleep] in
            do { try await sleep(Self.pendingTimeout) } catch { return } // cancelled: the phone answered
            guard let self, !Task.isCancelled, let pending = self.pending, pending.setId == setId,
                  pending.since == since else { return }
            self.pending = nil
            self.pendingExpiry = nil
        }
    }

    private func clearPending() {
        pending = nil
        pendingExpiry?.cancel()
        pendingExpiry = nil
    }

    @discardableResult
    private func send(_ action: WatchAction, reachableOnly: Bool = false) -> Bool {
        sender.send(WatchCommand(issuedAt: now(), action: action), reachableOnly: reachableOnly)
    }
}
