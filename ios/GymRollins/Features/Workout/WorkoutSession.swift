import Foundation
import GymCore
import Observation
import os

@MainActor
@Observable
final class WorkoutSession: Identifiable {
    nonisolated let id = UUID()
    private(set) var workout: Workout
    private(set) var clock: WorkoutClock
    private(set) var currentEntryId: UUID?
    /// The running rest. Every change is handed to `persistRest`, so a relaunched app (for example one started in
    /// the background by a Live Activity button) restores it.
    private(set) var rest: RestTimer? {
        didSet { if rest != oldValue { persistRest(rest) } }
    }
    /// Counts rests that ran out on their own (drives the rest-over haptic).
    private(set) var restCompletions = 0
    /// The rest whose end was already counted in `restCompletions` (it keeps running as overtime after that).
    private var countedRest: RestTimer?
    private(set) var lastError: String?
    /// The workout's default rest between working sets: today's rest if the day had one, else Settings'. Each
    /// exercise rests its own time or its suggestion from it (`workingRestSeconds(entryId:)`).
    var restSeconds: TimeInterval
    /// Warm-up rest for every exercise of this workout.
    var warmupRestSeconds: TimeInterval
    /// Whether logging a set starts the rest timer at all (RestSettingsSheet's "Rest timer between sets" toggle).
    var restEnabled = true

    /// Set once the local data was wiped under this session: it never writes (or notifies) again.
    private(set) var isAbandoned = false
    private let notifier: RestNotifier
    private let now: () -> Date
    private let persist: (Workout, WorkoutClock) throws -> Void
    private let previousBests: (String) throws -> ExerciseBests?
    private let saveFinished: (Workout, [PersonalRecord]) throws -> Void
    private let discard: () throws -> Void
    private let persistRest: (RestTimer?) -> Void
    /// Exercise id and workout default → the exercise's working rest (its own, else its suggestion).
    private let workingRest: (String, TimeInterval) -> TimeInterval
    /// Exercise id, seconds and workout default: keeps the exercise's rest for every workout.
    private let saveWorkingRest: (String, TimeInterval, TimeInterval) -> Void
    /// Typed values (`update`) are saved this long after the last keystroke, not on every one: a save writes the whole
    /// workout to the store on the main thread, which made typing stutter. Nil saves at once (tests). Anything else
    /// (a logged set, a structural edit, finishing) saves at once and takes a waiting typed save with it.
    private let typingSaveDelay: Duration?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    private static let log = Logger(subsystem: "com.rollins.gymrollins", category: "session")

    init(workout: Workout, clock: WorkoutClock, restSeconds: TimeInterval, warmupRestSeconds: TimeInterval,
         notifier: RestNotifier, now: @escaping () -> Date,
         persist: @escaping (Workout, WorkoutClock) throws -> Void,
         previousBests: @escaping (String) throws -> ExerciseBests?,
         saveFinished: @escaping (Workout, [PersonalRecord]) throws -> Void, discard: @escaping () throws -> Void,
         rest: RestTimer? = nil, persistRest: @escaping (RestTimer?) -> Void = { _ in },
         workingRest: @escaping (String, TimeInterval) -> TimeInterval = { $1 },
         saveWorkingRest: @escaping (String, TimeInterval, TimeInterval) -> Void = { _, _, _ in },
         typingSaveDelay: Duration? = nil) {
        self.workout = workout
        self.clock = clock
        self.restSeconds = restSeconds
        self.warmupRestSeconds = warmupRestSeconds
        self.notifier = notifier
        self.now = now
        self.persist = persist
        self.previousBests = previousBests
        self.saveFinished = saveFinished
        self.discard = discard
        self.persistRest = persistRest
        self.workingRest = workingRest
        self.saveWorkingRest = saveWorkingRest
        self.typingSaveDelay = typingSaveDelay
        self.rest = rest
        self.currentEntryId = workout.entriesWithUndoneSets.first?.id ?? workout.entries.first?.id
    }

    // MARK: Clock

    /// The session's clock (injected, fixed under UI tests).
    var currentDate: Date { now() }

    func elapsed(at date: Date) -> TimeInterval { clock.elapsed(at: date) }
    var isPaused: Bool { clock.isPaused }

    func togglePause() {
        clock = clock.isPaused ? clock.resuming(at: now()) : clock.pausing(at: now())
        save()
    }

    // MARK: Logging

    /// Moves the overview's "in progress" highlight. Logging never depends on it.
    func select(_ entryId: UUID) { currentEntryId = entryId }

    func entry(_ entryId: UUID) -> WorkoutEntry? { workout.entries.first { $0.id == entryId } }

    /// Updates the values of a set without completing it. No-op (and no save) when nothing changed.
    func update(entryId: UUID, setId: UUID, _ transform: (WorkoutSet) -> WorkoutSet) {
        let updated = workout.updatingSet(entryId: entryId, setId: setId, transform)
        guard updated != workout else { return }
        apply(updated, typed: true)
    }

    /// Updates several sets of one entry as one change (one save), each by its own transform (`SetEdit.changes`).
    /// No-op (and no save) when nothing changed.
    func update(entryId: UUID, sets transforms: [UUID: (WorkoutSet) -> WorkoutSet]) {
        let updated = transforms.reduce(workout) { w, change in
            w.updatingSet(entryId: entryId, setId: change.key, change.value)
        }
        guard updated != workout else { return }
        apply(updated, typed: true)
    }

    /// Completes the next undone set of `entryId` with the given values and starts the rest before the next set
    /// (none before a warm-up or drop set; after the exercise's last set the rest before the next exercise). Always acts on the
    /// entry the caller shows, never on `currentEntryId` (which may already have advanced).
    /// `sec` of nil keeps the set's existing duration. `weight` is stored with its pound number.
    /// `loggedAt` is when the set was really logged, when that isn't now (a tap on the watch that took a while to
    /// arrive): the set's completion time and its rest count from it.
    func logNextSet(entryId: UUID, weight: PoundWeight, reps: Int, sec: Int? = nil, loggedAt: Date? = nil) {
        guard let entry = entry(entryId), let next = entry.sets.first(where: { !$0.done }) else { return }
        let date = loggedAt ?? now()
        apply(workout.updatingSet(entryId: entryId, setId: next.id) {
            $0.with(weight: weight, reps: reps).with(sec: sec ?? $0.sec).completing(at: date)
        })
        restBeforeNextSet(entryId: entryId, at: date)
        advanceIfComplete(entryId)
    }

    /// After a set was logged: the rest before the next set (`RestBefore`). A warm-up or drop set comes next with no
    /// rest, so the rest still running (the one before the set just logged) ends. The exercise's last set starts the
    /// rest before the next exercise (owner, 2026-12-06), unless no exercise is left.
    private func restBeforeNextSet(entryId: UUID, at date: Date) {
        guard !isEntryComplete(entryId), let entry = entry(entryId) else {
            restBeforeNextExercise(after: entryId, at: date)
            return
        }
        switch entry.restBeforeNextSet {
        case .noRest: if rest != nil { skipRest() }
        case .afterWarmup: startRest(entryId: entryId, warmup: true, at: date)
        case .working: startRest(entryId: entryId, warmup: false, at: date)
        }
    }

    /// `logNextSet(entryId:weight:reps:sec:)` with a weight in kg: the set's pound number stays only while its kg does.
    func logNextSet(entryId: UUID, weightKg: Double, reps: Int, sec: Int? = nil) {
        let planned = entry(entryId)?.sets.first { !$0.done }?.weight
        logNextSet(entryId: entryId, weight: PoundWeight.replacing(planned, kg: weightKg), reps: reps, sec: sec)
    }

    /// Rates a logged working set ("Reps left?", `SetEffort`): one tap stores the reps in reserve, tapping the
    /// selected chip clears it. Leaves the rest timer and the current exercise alone; warm-ups and undone sets are
    /// ignored.
    func rateSet(entryId: UUID, setId: UUID, tapping choice: Int) {
        guard let set = entry(entryId)?.sets.first(where: { $0.id == setId }), set.done, !set.warmup else { return }
        update(entryId: entryId, setId: setId) { $0.with(rir: SetEffort.toggled($0.rir, tapping: choice)) }
    }

    /// Takes ✓ back from a set logged by mistake (owner, 2026-12-08: a calf set ticked by accident stayed logged and
    /// went into the next session's plan). Its values stay, so ✓ logs it again. The rest it started ends (there is
    /// nothing to rest from) and its exercise is the current one again. A set that isn't logged is left alone.
    func reopenSet(entryId: UUID, setId: UUID) {
        guard let set = entry(entryId)?.sets.first(where: { $0.id == setId }), set.done else { return }
        apply(workout.updatingSet(entryId: entryId, setId: setId) { $0.reopened() })
        if let rest, rest.startedAt == set.completedAt { skipRest() }
        currentEntryId = entryId
    }

    /// Completes every undone set of `entryId` and starts the rest timer; once every exercise is done there is
    /// nothing left to rest before.
    func logAllSets(entryId: UUID) {
        guard let entry = entry(entryId) else { return }
        let date = now()
        let updated = entry.sets.filter { !$0.done }.reduce(workout) { w, set in
            w.updatingSet(entryId: entryId, setId: set.id) { $0.completing(at: date) }
        }
        apply(updated)
        if isEntryComplete(entryId) {
            restBeforeNextExercise(after: entryId, at: date)
        } else {
            startRest(entryId: entryId, warmup: false, at: date)
        }
        advanceIfComplete(entryId)
    }

    /// The rest at `date`, or nil. A rest doesn't end when its time is up: it keeps running as overtime ("+0:20")
    /// until the next set is logged or it's skipped. Its end is counted once (`restCompletions`, the haptic).
    func activeRest(at date: Date) -> RestTimer? {
        guard let rest else { return nil }
        if rest.isFinished(at: date), countedRest != rest {
            countedRest = rest
            restCompletions += 1
        }
        return rest
    }

    /// The rest at `date` (overtime included), without counting its end: what views read while they draw (a view
    /// must never change observed state mid-update; iOS 27 aborts on it). `expireFinishedRest` counts it.
    func runningRest(at date: Date) -> RestTimer? { rest }

    /// Counts the end of a rest that has run out (for the haptic), once; the rest keeps running as overtime. Called
    /// from a timer, never while a view draws.
    func expireFinishedRest(at date: Date) {
        guard let rest, rest.isFinished(at: date) else { return }
        _ = activeRest(at: date)
    }

    func adjustRest(by seconds: TimeInterval) {
        guard let rest else { return }
        self.rest = rest.adjusted(by: seconds)
        notifier.schedule(endsAt: rest.adjusted(by: seconds).endsAt)
    }

    func skipRest() {
        rest = nil
        notifier.cancel()
    }

    /// The rest after a working set of the entry's exercise: its own, else its suggestion from `restSeconds`.
    func workingRestSeconds(entryId: UUID) -> TimeInterval {
        guard let exerciseId = entry(entryId)?.exerciseId else { return restSeconds }
        return workingRest(exerciseId, restSeconds)
    }

    /// Keeps `seconds` as the entry's exercise's rest in every workout; the other exercises keep theirs.
    func setWorkingRest(_ seconds: TimeInterval, entryId: UUID) {
        guard !isAbandoned, let exerciseId = entry(entryId)?.exerciseId else { return }
        saveWorkingRest(exerciseId, seconds, restSeconds)
    }

    // MARK: Editing

    func addSet(entryId: UUID) { apply(workout.appendingSet(entryId: entryId)) }

    func addWarmup(entryId: UUID, barKg: Double) {
        apply(workout.insertingWarmup(entryId: entryId, set: WorkoutSet(weightKg: barKg, reps: 10, warmup: true)))
    }

    func removeSet(entryId: UUID, setId: UUID) { apply(workout.removingSet(entryId: entryId, setId: setId)) }

    /// The set menu during the workout: warm-up, working, drop set or cool-down. Logged sets too (correcting what
    /// was done); the values and the ✓ stay.
    func setKind(entryId: UUID, setId: UUID, _ kind: SetKind) {
        update(entryId: entryId, setId: setId) { $0.with(kind: kind) }
    }

    /// Replaces the entry's exercise and reconciles equipment-dependent set data: every set takes
    /// the new exercise's volume `multiplier`; undone working sets move to `target` (done sets and warm-ups never do).
    func swap(entryId: UUID, to exerciseId: String, multiplier: Double, target: SwapTarget) {
        let replaced = workout.replacingExercise(entryId: entryId, exerciseId: exerciseId)
        let sets = replaced.entries.first { $0.id == entryId }?.sets ?? []
        let reconciled = sets.reduce(replaced) { w, set in
            w.updatingSet(entryId: entryId, setId: set.id) { current in
                let moved = !current.done && current.kind == .working
                    ? target.resolved(for: current) : ResolvedSet(weight: current.weight, reps: current.reps)
                return current.with(multiplier: multiplier).with(weight: moved.weight, reps: moved.reps)
            }
        }
        apply(reconciled)
    }

    func setNote(entryId: UUID, note: String?) { apply(workout.settingNote(entryId: entryId, note: note)) }

    func addExercises(_ ids: [String], makeEntry: (String) -> WorkoutEntry) {
        apply(workout.appendingEntries(ids.map(makeEntry)))
        if currentEntryId == nil { currentEntryId = workout.entries.first?.id }
    }

    /// Moves the whole exercise (all its sets) so it is the `index`-th of the workout: an exercise can be done earlier
    /// or later than planned.
    func moveEntry(_ entryId: UUID, to index: Int) {
        let moved = workout.movingEntry(entryId: entryId, to: index)
        guard moved != workout else { return }
        apply(moved)
    }

    func removeEntry(_ entryId: UUID) {
        apply(workout.removingEntry(entryId: entryId))
        if currentEntryId == entryId { currentEntryId = workout.entriesWithUndoneSets.first?.id ?? workout.entries.first?.id }
    }

    // MARK: Finish

    /// Completes every undone set at `date` (default now; the chosen end when finishing at the last set, so no set
    /// is stamped after the workout's end).
    func markAllDone(at date: Date? = nil) { apply(workout.markingAllDone(at: date ?? now())) }

    /// The earlier end to offer when the last set was long ago (`IdleFinish`), or nil. The rest it counts after that
    /// set is the working rest of its exercise.
    func idleFinishSuggestion() -> Date? {
        IdleFinish.suggestedEnd(completedAt: completedSetDates, clock: clock, restSeconds: lastLoggedRestSeconds,
                                now: now())
    }

    /// The working rest of the exercise whose set was logged last, else the workout's default.
    private var lastLoggedRestSeconds: TimeInterval {
        let latest = workout.entries.compactMap { entry in
            entry.sets.compactMap(\.completedAt).max().map { (entryId: entry.id, at: $0) }
        }.max { $0.at < $1.at }
        return latest.map { workingRestSeconds(entryId: $0.entryId) } ?? restSeconds
    }

    /// When the latest set was logged, or nil when none was.
    var lastSetAt: Date? { completedSetDates.max() }

    private var completedSetDates: [Date] { workout.entries.flatMap(\.sets).compactMap(\.completedAt) }

    /// The latest thing known to have happened in this workout: its last logged set, else its start
    /// (`WatchLogTime.completionDate`'s floor for a set logged on the watch).
    var latestLoggedDate: Date { completedSetDates.max() ?? workout.startedAt }

    /// The workout's duration if it ends at `end` (pauses excluded).
    func duration(endingAt end: Date) -> TimeInterval { clock.duration(endingAt: end) }

    /// Saves the finished workout and returns its summary (records computed against pre-save bests).
    /// `end` (default now) is when it ended: duration, calories and the Health export all follow it.
    /// On failure the workout stays in progress, `lastError` explains it, and the error is rethrown
    /// so the caller can offer a retry.
    func finish(discardingUndone: Bool, endingAt end: Date? = nil) throws -> WorkoutSummary {
        do {
            let summary = try finishOrThrow(discardingUndone: discardingUndone, end: end ?? now())
            lastError = nil
            return summary
        } catch {
            report("Couldn't finish the workout. Try again.", error)
            throw error
        }
    }

    private func finishOrThrow(discardingUndone: Bool, end: Date) throws -> WorkoutSummary {
        guard !isAbandoned else { throw CocoaError(.userCancelled) }
        cancelPendingSave() // the finished workout is written below; a late typed save must not reopen it
        let finished = workout.with(endedAt: nil, pausedSeconds: clock.pausedSeconds(endingAt: end))
            .finished(at: end, discardingUndone: discardingUndone)
        let bests = try Dictionary(uniqueKeysWithValues: Set(finished.entries.map(\.exerciseId)).compactMap { id in
            try previousBests(id).map { (id, $0) }
        })
        let summary = WorkoutSummary(workout: finished, previousBests: bests)
        try saveFinished(finished, summary.records)
        notifier.cancel()
        rest = nil
        workout = finished
        return summary
    }

    /// Deletes the in-progress workout. Returns false (and sets `lastError`) when that failed, in
    /// which case the workout is still saved and the flow must stay open.
    @discardableResult
    func discardWorkout() -> Bool {
        guard !isAbandoned else { return true }
        cancelPendingSave()
        do {
            try discard()
            notifier.cancel()
            rest = nil
            return true
        } catch {
            report("Couldn't discard the workout. Try again.", error)
            return false
        }
    }

    /// The local data was wiped (sign-out, account switch or deletion): cancels the rest notification and makes
    /// every later edit, finish or discard a no-op, so this workout can't be written back.
    func abandon() {
        cancelPendingSave()
        isAbandoned = true
        notifier.cancel()
        rest = nil
    }

    // MARK: Private

    /// `typed`: a value typed in a box, saved after `typingSaveDelay` (`saveSoon`).
    private func apply(_ new: Workout, typed: Bool = false) {
        workout = new
        if typed { saveSoon() } else { save() }
    }

    /// Saves after `typingSaveDelay`, once the keystrokes stop; at once without a delay.
    private func saveSoon() {
        guard let delay = typingSaveDelay else { return save() }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// Writes a typed value still waiting for its save now (the app goes to the background).
    func saveTypedNow() {
        guard pendingSave != nil else { return }
        save()
    }

    private func cancelPendingSave() {
        pendingSave?.cancel()
        pendingSave = nil
    }

    private func save() {
        cancelPendingSave()
        guard !isAbandoned else { return }
        do { try persist(workout, clock); lastError = nil }
        catch { report("Couldn't save your last change. Keep going; we'll retry.", error) }
    }

    /// `warmup`: the shorter rest after the warm-ups, before the first set that follows them.
    /// The exercise `entryId` is done: the rest before the next exercise, the finished one's working rest. With every
    /// exercise done there is none, and the one still running ends.
    private func restBeforeNextExercise(after entryId: UUID, at date: Date) {
        if workout.entriesWithUndoneSets.isEmpty {
            if rest != nil { skipRest() }
        } else {
            startRest(entryId: entryId, warmup: false, at: date)
        }
    }

    private func startRest(entryId: UUID, warmup: Bool, at date: Date) {
        guard restEnabled, !isAbandoned else { return }
        let timer = RestTimer(startedAt: date, duration: warmup ? warmupRestSeconds : workingRestSeconds(entryId: entryId))
        rest = timer
        notifier.schedule(endsAt: timer.endsAt)
    }

    private func advanceIfComplete(_ entryId: UUID) {
        guard isEntryComplete(entryId) else { return }
        currentEntryId = workout.entriesWithUndoneSets.first?.id ?? entryId
    }

    private func isEntryComplete(_ entryId: UUID) -> Bool {
        entry(entryId)?.sets.allSatisfy(\.done) ?? false
    }

    private func report(_ message: String, _ error: Error) {
        Self.log.error("\(message, privacy: .public) \(error.localizedDescription, privacy: .public)")
        lastError = message
    }
}
