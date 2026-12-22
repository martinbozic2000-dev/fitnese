import Foundation
import GymWatchLink
import Observation
import WatchKit

/// Wires the watch app together (plan 17): WatchConnectivity → `WatchWorkoutModel` (what the screens show), the
/// HealthKit session (`WorkoutRecorder`, driven by `WatchRecorderPolicy`), the rest-over haptic, and the motion
/// recording that runs with the session and goes to the phone when it ends.
@MainActor
@Observable
final class WatchAppModel {
    let workout: WatchWorkoutModel
    let recorder = WorkoutRecorder()
    /// Observable by itself: the workout screen's motion mark reads it.
    let motion = MotionRecorder()
    @ObservationIgnored private let link: WatchConnectivityLink
    @ObservationIgnored private var hapticTask: Task<Void, Never>?
    @ObservationIgnored private var recheckTask: Task<Void, Never>?
    @ObservationIgnored private var repTask: Task<Void, Never>?
    /// The app is in the foreground (a session can only be started then, unless the phone woke it for one).
    @ObservationIgnored var isActive = true {
        didSet { if isActive && !oldValue { drive() } }
    }
    /// A rest that ended more than this long before the watch heard of it doesn't buzz.
    static let lateHapticLimit: TimeInterval = 5

    init() {
        let link = WatchConnectivityLink()
        self.link = link
        workout = WatchWorkoutModel(sender: link)
        link.onState = { [weak self] state in self?.received(state) }
        link.onActivated = { [weak self] in
            self?.workout.requestState()
            self?.sendMotionRecordings() // left over from an earlier run
        }
        link.onReachabilityChange = { [weak self] reachable in
            guard reachable else { return }
            self?.workout.requestState()
            self?.sendMotionRecordings() // one whose transfer failed, or that finished while the session wasn't up
        }
        recorder.onRunningChange = { [weak self] running in self?.followSession(running) }
        recorder.onHeartRate = { [weak self] bpm in self?.workout.heartRateMeasured(bpm) }
        link.activate()
    }

    var isPhoneReachable: Bool { link.isReachable }

    /// The phone started a workout and woke this app for it (`HKHealthStore.startWatchApp`).
    func startedFromPhone() {
        Task {
            let running = workout.workout
            await recorder.start(workoutId: running?.id, name: running?.name, startDate: running?.startedAt ?? Date())
            drive()
            recheckUnattached()
        }
    }

    /// A session without its phone workout yet is re-checked after the grace period even if no state arrives — or
    /// none ever did (`WatchRecorderPolicy` then ends it unsaved) — and again until it's attached or ended, in case a
    /// state arrives late or the recorder was busy.
    private func recheckUnattached() {
        guard recheckTask == nil,
              let delay = WatchRecorderPolicy.recheckDelay(recorder: recorder.status, now: Date()) else { return }
        recheckTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.recheckTask = nil
            self.drive()
            self.recheckUnattached()
        }
    }

    /// "Snemaj" on the watch: starts recording the running phone workout now, in the foreground, where HealthKit can
    /// ask for access (a session the phone woke in the background can't, so it may have failed).
    func startRecordingNow() {
        guard let running = workout.workout, !recorder.status.isRunning else { return }
        let start = max(running.startedAt, Date().addingTimeInterval(-WatchRecorderPolicy.maxBackdate))
        Task {
            await recorder.prepare()
            await recorder.start(workoutId: running.id, name: running.name, startDate: min(start, Date()))
            if recorder.status.isRunning { drive() }
        }
    }

    func recoverWorkout() {
        Task {
            await recorder.recover()
            drive()
            recheckUnattached()
        }
    }

    // MARK: Private

    /// Motion is recorded, and reps are counted from it, exactly while the workout session runs.
    private func followSession(_ running: Bool) {
        if running {
            motion.start(workoutId: recorder.status.workoutId)
            startCountingReps()
        } else {
            repTask?.cancel()
            repTask = nil
            motion.stop { [weak self] in self?.sendMotionRecordings() }
        }
    }

    /// Every few seconds: the reps in the motion since the last logged set become what the shown set's card offers
    /// (automatic rep counting, step 2). The session keeps the app running with the wrist down, so a set confirmed
    /// by double tap without a look at the screen is logged with the counted reps too.
    private func startCountingReps() {
        repTask?.cancel()
        repTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(WatchWorkoutModel.countingInterval))
                guard !Task.isCancelled, let self else { return }
                await self.countReps()
            }
        }
    }

    /// Once the counted reps have stopped the set looks done: its window opens by itself, with a tap on the wrist,
    /// and waits to be confirmed (owner, 2026-12-10).
    private func countReps() async {
        guard motion.isRecording, let setId = workout.next?.setId,
              let seconds = workout.countingSeconds(at: Date()) else { return }
        let counted = await Self.lastSet(in: motion.repSamples, seconds: seconds)
        // Another exercise than the shown one, for sure: it opens, and the next count (its set's) goes on from there.
        if let counted, counted.quiet <= ExerciseRecognizer.freshness, let signature = counted.signature,
           workout.considerMotion(signature, for: setId) {
            WKInterfaceDevice.current().play(.start)
            return
        }
        let wasAsking = workout.confirmingSetId
        var lastRepAt: Date?
        if let counted, WatchWorkoutModel.repsHaveStopped(quiet: counted.quiet, period: counted.group.period) {
            lastRepAt = Date().addingTimeInterval(-counted.quiet)
        }
        workout.setCountedReps(counted?.group.reps, for: setId, lastRepAt: lastRepAt)
        if let asking = workout.confirmingSetId, asking != wasAsking {
            WKInterfaceDevice.current().play(.directionUp)
        }
    }

    private struct CountedSet: Sendable {
        let group: RepGroup
        /// Seconds since its last rep.
        let quiet: TimeInterval
        let signature: MotionSignature?
    }

    /// The last set in the newest `seconds` of motion, how long ago its last rep was and how it moved. Off the main actor: a few
    /// milliseconds of arithmetic over three minutes of motion.
    private nonisolated static func lastSet(in samples: RepSampleBuffer,
                                            seconds: TimeInterval) async -> CountedSet? {
        await Task.detached(priority: .utility) { () -> CountedSet? in
            let channels = samples.latest(seconds: seconds)
            guard let group = RepCounter.lastSet(channels: channels, rate: samples.rate) else { return nil }
            // The stretch ends now; it may be shorter than asked for (recording started later).
            let length = Double(channels.first?.count ?? 0) / samples.rate
            return CountedSet(group: group, quiet: max(0, length - group.end),
                              signature: MotionSignature(channels: channels, rate: samples.rate, group: group))
        }.value
    }

    /// Logs the next set and, when the tap was sent, answers with a tap on the wrist: a set confirmed by double tap
    /// is confirmed without a look at the screen.
    func logSetWithHaptic() {
        let before = workout.lastLogSentAt
        workout.logSet()
        if workout.lastLogSentAt != before { WKInterfaceDevice.current().play(.success) }
    }

    private func sendMotionRecordings() {
        for file in motion.pendingFiles() { link.send(motionFile: file) }
    }

    private func received(_ state: WatchState) {
        guard workout.receive(state) else { return } // older than what's shown: out-of-order delivery
        if let name = WatchRecorderPolicy.recordingName(state: state, recorder: recorder.status) {
            recorder.updateName(name)
        }
        scheduleRestHaptic()
        drive()
    }

    /// Takes the recorder one step toward what the phone's state asks for, then looks again.
    private func drive() {
        guard !recorder.isBusy else { return }
        // No phone state yet (the link may never deliver): the policy still ends an orphan session after the grace.
        let state = workout.state
        let step = WatchRecorderPolicy.step(state: state, recorder: recorder.status, now: Date())
        switch step {
        case .none:
            return
        case .start(let workoutId, let startDate):
            guard isActive else { return } // HealthKit only starts a session from the foreground
            start(workoutId: workoutId, name: state?.workout?.name, startDate: startDate)
        case .attach(let workoutId):
            recorder.attach(workoutId: workoutId, name: state?.workout?.name ?? "")
            drive()
        case .claim(let workoutId):
            workout.sendHealthClaim(workoutId: workoutId)
            recorder.markClaimSent()
        case .pause:
            recorder.pause()
        case .resume:
            recorder.resume()
        case .end(let save, let endDate):
            end(save: save, endDate: endDate)
        }
    }

    private func start(workoutId: UUID, name: String?, startDate: Date) {
        Task {
            await recorder.start(workoutId: workoutId, name: name, startDate: startDate)
            if recorder.status.isRunning { drive() }
        }
    }

    /// Ends the session; a saved one tells the phone (which then never exports its own copy).
    private func end(save: Bool, endDate: Date) {
        let workoutId = recorder.status.workoutId
        Task {
            let heartRate = await recorder.end(save: save, endDate: endDate)
            if let workoutId, let heartRate {
                workout.sendHealthRecorded(workoutId: workoutId, averageHeartRate: heartRate.average,
                                           maxHeartRate: heartRate.max)
            }
            drive() // a new phone workout may be waiting
        }
    }

    /// Buzzes when the phone's rest runs out. The workout session keeps the app running with the wrist down, so a
    /// sleeping task is enough; a rest skipped or extended meanwhile is a new state and reschedules.
    private func scheduleRestHaptic() {
        hapticTask?.cancel()
        guard let rest = workout.workout?.rest else { return }
        let delay = rest.endsAt.timeIntervalSinceNow
        guard delay > -Self.lateHapticLimit else { return } // ended long ago (the watch was away): no late buzz
        hapticTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self, self.workout.takeRestFinished(at: Date()) else { return }
            WKInterfaceDevice.current().play(.notification)
        }
    }
}
