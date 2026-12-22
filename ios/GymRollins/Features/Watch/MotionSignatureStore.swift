import Foundation
import GymCore
import GymWatchLink
import Observation

/// How the owner's exercises move on the wrist, learned from the watch's motion recordings (`MotionLearning`): the watch
/// is sent the running workout's, so it can tell which exercise is being done. Every recording is read once, off the
/// main thread; what it taught is kept next to the recordings, so erasing them erases it too.
@MainActor
@Observable
final class MotionSignatureStore {
    private(set) var library: MotionSignatureLibrary
    /// What the watch is sent, looked up once per exercise (the watch's state is built on every change of a workout).
    @ObservationIgnored private var byExercise: [String: [MotionSignature]] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherLook = false
    /// Bumped by `reset`: what was still being learned then belongs to erased recordings.
    @ObservationIgnored private var generation = 0

    /// Not a recording's name, so `MotionRecordingStore.files()` leaves it out.
    nonisolated static var file: URL {
        MotionRecordingStore.directory.appendingPathComponent("exercise-signatures.json")
    }

    init() { library = Self.load() }

    private static func load() -> MotionSignatureLibrary {
        guard let data = try? Data(contentsOf: file),
              let library = try? JSONDecoder().decode(MotionSignatureLibrary.self, from: data),
              library.isCurrent else { return MotionSignatureLibrary() }
        return library
    }

    func signatures(for exerciseId: String) -> [MotionSignature] {
        let library = self.library // read first: whoever asks is told when more is learned
        if let known = byExercise[exerciseId] { return known }
        let found = library.signatures(for: exerciseId)
        byExercise[exerciseId] = found
        return found
    }

    /// Learns the recordings not read yet. `workouts` is only asked for when there are any.
    func learnNewRecordings(workouts: () throws -> [Workout], now: Date) {
        guard task == nil else {
            needsAnotherLook = true
            return
        }
        let files = MotionRecordingStore.files().filter { !library.contains($0.lastPathComponent) }
        guard !files.isEmpty, let saved = try? workouts() else { return }
        let known = saved.compactMap(Self.learnable)
        let before = library
        let generation = generation
        task = Task { [weak self] in
            let learned = await Self.learn(files, into: before, workouts: known, now: now)
            guard let self, self.generation == generation else { return }
            self.task = nil
            if learned != self.library {
                self.library = learned
                self.byExercise = [:]
                self.save()
            }
            if self.needsAnotherLook {
                self.needsAnotherLook = false
                self.onNeedsLook?()
            }
        }
    }

    /// A recording arrived while others were being read: asks for `learnNewRecordings` again.
    @ObservationIgnored var onNeedsLook: (() -> Void)?

    /// The recordings were erased.
    func reset() {
        generation += 1
        task?.cancel()
        task = nil
        needsAnotherLook = false
        library = MotionSignatureLibrary()
        byExercise = [:]
    }

    private nonisolated static func learn(_ files: [URL], into library: MotionSignatureLibrary,
                                          workouts: [MotionLearning.Workout],
                                          now: Date) async -> MotionSignatureLibrary {
        await Task.detached(priority: .utility) {
            var library = library
            for file in files {
                guard let data = try? Data(contentsOf: file) else { continue }
                library.learn(file: file.lastPathComponent, data: data, workouts: workouts, now: now)
            }
            return library
        }.value
    }

    static func learnable(_ workout: Workout) -> MotionLearning.Workout? {
        guard let end = workout.endedAt else { return nil }
        let sets = workout.entries.flatMap { entry in
            entry.sets.compactMap { set -> MotionLearning.Workout.DoneSet? in
                guard set.done, let at = set.completedAt else { return nil }
                return MotionLearning.Workout.DoneSet(exerciseId: entry.exerciseId, reps: set.reps, completedAt: at)
            }
        }
        return MotionLearning.Workout(id: workout.id, start: workout.startedAt, end: end, sets: sets)
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: MotionRecordingStore.directory,
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(library).write(to: Self.file, options: .atomic)
        } catch {
            AppEnvironment.log.error("Saving the exercise signatures failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
