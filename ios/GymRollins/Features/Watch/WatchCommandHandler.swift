import Foundation
import GymCore
import GymWatchLink
import os

/// Applies Apple Watch commands on the phone (plan 17). Workout actions become `WorkoutActivityAction`s and go through
/// `WorkoutSession.perform` — the Live Activity's path, with its stale-tap rules — so the watch never has logging logic
/// of its own. Each command id is applied once (the ledger survives relaunches).
@MainActor
final class WatchCommandHandler {
    enum Outcome: Equatable {
        case applied
        /// Didn't apply any more (stale, another workout, out-of-range values) or wasn't allowed.
        case ignored
        /// Already applied (the same command delivered twice).
        case duplicate
        /// The watch asked for the current state.
        case stateRequested
    }

    struct Hooks {
        var session: @MainActor () -> WorkoutSession?
        var exercise: @MainActor (String) -> Exercise?
        /// Apple Health is on in the app.
        var healthEnabled: @MainActor () -> Bool
        /// Starts today's workout; false when there's nothing to start.
        var startToday: @MainActor () -> Bool
        /// The watch's claim to write this workout to Health was accepted.
        var acceptClaim: @MainActor (UUID) -> Void
        /// The watch wrote this workout to Health.
        var recorded: @MainActor (UUID) -> Void
        /// Starts a routine; false when it can't (one is running, or it's gone).
        var startRoutine: @MainActor (UUID) -> Bool = { _ in false }
        /// Finishes the running workout (done sets saved, undone dropped); false when it couldn't.
        var finish: @MainActor (UUID) -> Bool = { _ in false }
        /// The watch's heart rate now, for the running workout.
        var heartRate: @MainActor (UUID, Int) -> Void = { _, _ in }
        /// What the watch counted for a set of the running workout as it was logged.
        var repCount: @MainActor (UUID, RepCountEntry) -> Void = { _, _ in }
    }

    static let ledgerKey = "watchCommandLedger"
    /// How far apart the watch's copy of the rest start and the phone's may be (JSON dates round-trip exactly).
    static let restMatchTolerance: TimeInterval = 0.5
    private static let log = Logger(subsystem: "com.rollins.gymrollins", category: "watch")

    private let defaults: UserDefaults
    private let hooks: Hooks
    private var ledger: WatchCommandLedger

    init(defaults: UserDefaults, hooks: Hooks) {
        self.defaults = defaults
        self.hooks = hooks
        ledger = defaults.data(forKey: Self.ledgerKey)
            .flatMap { try? JSONDecoder().decode(WatchCommandLedger.self, from: $0) } ?? WatchCommandLedger()
    }

    func handle(_ command: WatchCommand) -> Outcome {
        guard !ledger.contains(command.id) else { return .duplicate }
        let outcome = apply(command.action, issuedAt: command.issuedAt)
        // Neither is an action to apply once: a state request, and the heart rate the watch sends every few seconds
        // (remembering each would rewrite the ledger that often).
        switch command.action {
        case .requestState, .heartRate: break
        default: remember(command.id)
        }
        if outcome == .ignored {
            Self.log.notice("Watch command ignored: it no longer applies (\(String(describing: command.action), privacy: .public))")
        }
        return outcome
    }

    // MARK: Private

    private func apply(_ action: WatchAction, issuedAt: Date) -> Outcome {
        switch action {
        case .requestState:
            return .stateRequested
        case .heartRate(let workoutId, let bpm):
            guard let session = hooks.session(), session.workout.id == workoutId, session.workout.endedAt == nil,
                  (25...250).contains(bpm) else { return .ignored }
            hooks.heartRate(workoutId, bpm)
            return .applied
        case .repCount(let workoutId, let setId, let counted, let planned, let onWatch):
            // Kept for the motion export only: the set itself is logged by its own command (or on the phone).
            guard let session = hooks.session(), session.workout.id == workoutId,
                  session.workout.entries.contains(where: { $0.sets.contains { $0.id == setId } }),
                  DomainLimits.setReps.contains(planned),
                  counted.map({ DomainLimits.setReps.contains($0) }) ?? true else {
                return .ignored
            }
            hooks.repCount(setId, RepCountEntry(counted: counted, planned: planned, onWatch: onWatch, at: issuedAt))
            return .applied
        case .startToday:
            guard hooks.session() == nil else { return .ignored }
            return hooks.startToday() ? .applied : .ignored
        case .startRoutine(let routineId):
            guard hooks.session() == nil else { return .ignored }
            return hooks.startRoutine(routineId) ? .applied : .ignored
        case .addSet(let workoutId, let entryId):
            guard let session = hooks.session(), session.workout.id == workoutId, session.workout.endedAt == nil,
                  session.entry(entryId) != nil else { return .ignored }
            session.addSet(entryId: entryId)
            return .applied
        case .showEntry(let workoutId, let entryId):
            guard let session = hooks.session(), session.workout.id == workoutId, session.workout.endedAt == nil,
                  session.entry(entryId) != nil else { return .ignored }
            session.select(entryId)
            return .applied
        case .togglePause(let workoutId):
            guard let session = hooks.session(), session.workout.id == workoutId, session.workout.endedAt == nil else {
                return .ignored
            }
            session.togglePause()
            return .applied
        case .finish(let workoutId):
            guard let session = hooks.session(), session.workout.id == workoutId, session.workout.endedAt == nil else {
                return .ignored
            }
            return hooks.finish(workoutId) ? .applied : .ignored
        case .healthClaim(let workoutId):
            let running = hooks.session().flatMap { $0.workout.endedAt == nil && !$0.isAbandoned ? $0.workout.id : nil }
            guard WatchHealthRules.phoneAcceptsClaim(workoutId: workoutId, runningWorkoutId: running,
                                                     healthEnabled: hooks.healthEnabled()) else { return .ignored }
            hooks.acceptClaim(workoutId)
            return .applied
        case .healthRecorded(let workoutId, let average, let max):
            Self.log.info("Watch saved workout \(workoutId, privacy: .public) (avg HR \(average ?? 0), max \(max ?? 0))")
            hooks.recorded(workoutId)
            return .applied
        case .logSet, .extendRest, .skipRest, .showExercise:
            guard let session = hooks.session(), let activity = activityAction(action, session: session) else {
                return .ignored
            }
            // A set is done when it was tapped on the watch, not when the tap got here (`WatchLogTime`).
            var loggedAt: Date?
            if case .logSet = action {
                loggedAt = WatchLogTime.completionDate(issuedAt: issuedAt, now: session.currentDate,
                                                       notBefore: session.latestLoggedDate)
            }
            return session.perform(activity, exercise: hooks.exercise, loggedAt: loggedAt) ? .applied : .ignored
        }
    }

    /// The Live Activity action for a workout command, nil when it can't apply (bad values, a rest other than the one
    /// the watch saw).
    private func activityAction(_ action: WatchAction, session: WorkoutSession) -> WorkoutActivityAction? {
        switch action {
        case .logSet(let workoutId, let entryId, let setId, let weight, let unit, let reps):
            guard weight.isFinite, DomainLimits.setReps.contains(reps),
                  let planned = session.entry(entryId)?.sets.first(where: { $0.id == setId }) else { return nil }
            let logged = WatchStateMapper.loggedWeight(weight: weight, unit: unit, planned: planned.weight)
            guard DomainLimits.setWeightKg.contains(logged.kg) else { return nil }
            return .logSet(workoutId: workoutId, entryId: entryId, setId: setId, weightKg: logged.kg,
                           weightLb: logged.lb, reps: reps)
        case .extendRest(let workoutId, let entryId, let startedAt, let seconds):
            guard isCurrentRest(startedAt, in: session), seconds.isFinite, seconds > 0, seconds <= 600 else { return nil }
            return .extendRest(workoutId: workoutId, entryId: entryId, seconds: seconds)
        case .skipRest(let workoutId, let entryId, let startedAt):
            guard isCurrentRest(startedAt, in: session) else { return nil }
            return .skipRest(workoutId: workoutId, entryId: entryId)
        case .showExercise(let workoutId, let fromEntryId, let direction):
            return .showExercise(workoutId: workoutId, fromEntryId: fromEntryId,
                                 step: direction == .next ? .next : .previous)
        case .startToday, .startRoutine, .addSet, .togglePause, .finish, .healthClaim, .healthRecorded, .requestState,
             .showEntry, .heartRate, .repCount:
            return nil
        }
    }

    /// A queued +30s / Skip must not land on a later rest.
    private func isCurrentRest(_ startedAt: Date, in session: WorkoutSession) -> Bool {
        guard let rest = session.activeRest(at: session.currentDate) else { return false }
        return abs(rest.startedAt.timeIntervalSince(startedAt)) <= Self.restMatchTolerance
    }

    private func remember(_ id: UUID) {
        ledger = ledger.recording(id)
        do {
            defaults.set(try JSONEncoder().encode(ledger), forKey: Self.ledgerKey)
        } catch {
            Self.log.error("Saving the watch ledger failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// The watch's heart rate for a running workout, as it last arrived.
struct LiveHeartRate: Equatable {
    /// Older than this, it isn't shown (the watch stopped sending: out of reach, or its session ended).
    static let freshFor: TimeInterval = 20

    let workoutId: UUID
    let bpm: Int
    let at: Date

    /// The bpm to show for `workoutId` at `now`, nil when stale or for another workout.
    func shown(for workoutId: UUID, at now: Date) -> Int? {
        workoutId == self.workoutId && now.timeIntervalSince(at) <= Self.freshFor ? bpm : nil
    }
}
