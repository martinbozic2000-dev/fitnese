import Foundation
import GymCore
import GymWatchLink

/// The Apple Watch's motion recordings on this phone (automatic rep counting, step 1). The watch link moves each one
/// here as it arrives; Settings exports them with labels; erasing the phone's data removes them.
@MainActor
enum MotionRecordingStore {
    nonisolated static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MotionRecordings", isDirectory: true)
    }

    static func files() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { MotionRecordingFormat.isFileName($0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static var count: Int { files().count }

    static func removeAll() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return }
        do { try fm.removeItem(at: directory) } catch {
            AppEnvironment.log.error("Remove motion recordings failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// labels.json for `files`: each recording's workout (the watch's, else the one it overlaps most) with its done
    /// sets and their windows. A file that doesn't read is left out.
    static func labels(files: [URL], workouts: [Workout], exerciseName: (String) -> String, now: Date) -> MotionLabels {
        let candidates = workouts.compactMap { workout -> MotionWorkoutMatch.Candidate? in
            let end = workout.endedAt ?? workout.entries.flatMap(\.sets).compactMap(\.completedAt).max()
            return end.map { MotionWorkoutMatch.Candidate(id: workout.id, start: workout.startedAt, end: $0) }
        }
        let byId = Dictionary(workouts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var recordings: [MotionLabels.Recording] = []
        for file in files {
            guard let data = try? Data(contentsOf: file),
                  let recording = try? MotionRecordingCodec.decode(data) else { continue }
            let header = recording.header
            let workout = MotionWorkoutMatch.match(workoutId: header.workoutId, start: header.startedAt,
                                                   end: recording.endedAt, candidates: candidates)
                .flatMap { byId[$0] }
            recordings.append(MotionLabels.Recording(
                file: file.lastPathComponent, header: header, samples: recording.samples.count,
                durationSeconds: recording.duration,
                workout: workout.map { labeled($0, recordingStart: header.startedAt, exerciseName: exerciseName) }))
        }
        return MotionLabels(exportedAt: now, recordings: recordings)
    }

    private static func labeled(_ workout: Workout, recordingStart: Date,
                                exerciseName: (String) -> String) -> MotionLabels.Workout {
        let completions = workout.entries.flatMap(\.sets).compactMap { set -> (setId: UUID, completedAt: Date)? in
            guard set.done, let at = set.completedAt else { return nil }
            return (set.id, at)
        }
        let windows = Dictionary(MotionSetWindows.windows(completions: completions, workoutStart: workout.startedAt)
            .map { ($0.setId, $0) }, uniquingKeysWith: { first, _ in first })
        var sets: [MotionLabels.DoneSet] = []
        for (entryIndex, entry) in workout.entries.enumerated() {
            for (setIndex, set) in entry.sets.enumerated() {
                guard set.done, let completedAt = set.completedAt, let window = windows[set.id] else { continue }
                sets.append(MotionLabels.DoneSet(
                    setId: set.id, exerciseId: entry.exerciseId, exerciseName: exerciseName(entry.exerciseId),
                    exerciseNumber: entryIndex + 1, setNumber: setIndex + 1, reps: set.reps, weightKg: set.weightKg,
                    seconds: set.sec, kind: kind(set), completedAt: completedAt, windowStart: window.start,
                    windowEnd: window.end, recordingStart: recordingStart))
            }
        }
        sets.sort { $0.completedAt < $1.completedAt }
        return MotionLabels.Workout(id: workout.id, name: workout.name, startedAt: workout.startedAt,
                                    endedAt: workout.endedAt, sets: sets)
    }

    private static func kind(_ set: WorkoutSet) -> String {
        if set.warmup { return "warmup" }
        switch set.style {
        case .drop: return "drop"
        case .cooldown: return "cooldown"
        case nil: return "working"
        }
    }
}
