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
    private var pending: (setId: UUID, since: Date)?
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
        state = newState
        if let entryId = newState.workout?.next?.entryId { lastEntryId = entryId }
        if newState.workout == nil {
            lastEntryId = nil
            lastLogSentAt = nil
        }
        if let edit, edit.setId != newState.workout?.next?.setId { self.edit = nil }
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

    public var reps: Int? {
        guard let next else { return nil }
        return edit?.setId == next.setId ? edit?.reps ?? next.reps : next.reps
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
        guard let workout, let next, next.canLog, let weight, let reps, !isLogging else { return }
        let sent = send(.logSet(workoutId: workout.id, entryId: next.entryId, setId: next.setId, weight: weight,
                                unit: next.grid.unit, reps: reps))
        if sent {
            lastLogSentAt = now()
            startPending(setId: next.setId)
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
        guard let next, next.canLog, !isLogging else { return false }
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
