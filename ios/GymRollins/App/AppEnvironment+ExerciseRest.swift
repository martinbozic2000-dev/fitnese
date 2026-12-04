import Foundation
import GymCore

/// Rest per exercise (`ExerciseRestStore` + the `ExerciseRest` suggestion): what the workout session and Today's
/// plan editor read and write through their injected closures. An exercise the owner set no rest for follows the rest
/// they usually take on it (`usualRest`), measured from their latest workouts, so it moves with their habits.
extension AppEnvironment {
    /// The rest after a working set of `exerciseId`, with `defaultSec` as the workout's (or the day's) default.
    func workingRest(exerciseId: String, defaultSec: Int) -> Int {
        ExerciseRest.working(custom: exerciseRests.custom(exerciseId), exercise: library.exercise(exerciseId),
                             defaultSec: defaultSec, usual: usualRest(exerciseId: exerciseId))
    }

    /// The exercise's suggested working rest: the owner's usual one, else the one by its type.
    func suggestedRest(exerciseId: String?, defaultSec: Int) -> Int {
        let exercise = exerciseId.flatMap { library.exercise($0) }
        return ExerciseRest.suggested(for: exercise, defaultSec: defaultSec,
                                      usual: exerciseId.flatMap { usualRest(exerciseId: $0) })
    }

    /// Keeps `seconds` as the exercise's rest in every workout. Its suggestion is kept as none, so the exercise
    /// follows the suggestion again (its usual rest, and later default changes).
    func setWorkingRest(_ seconds: Int, exerciseId: String, defaultSec: Int) {
        let exercise = library.exercise(exerciseId)
        exerciseRests.set(ExerciseRest.custom(choosing: seconds, exercise: exercise, defaultSec: defaultSec,
                                              usual: usualRest(exerciseId: exerciseId)),
                          for: exerciseId)
    }

    /// The rest the owner usually takes between working sets of `exerciseId` in their latest finished workouts
    /// (`ActualRest.usual`), or nil before there are enough measured rests. Kept until the workouts change.
    func usualRest(exerciseId: String) -> Int? {
        if usualRestMemo.revision != dataRevision {
            usualRestMemo = UsualRestMemo(revision: dataRevision)
        }
        if let known = usualRestMemo.rests[exerciseId] { return known }
        let entries = ((try? workouts.sessions(exerciseId: exerciseId, limit: ActualRest.sessionCount)) ?? [])
            .map(\.entry)
        let usual = ActualRest.usual(entries: entries, mode: library.exercise(exerciseId)?.mode ?? .reps)
        usualRestMemo.rests[exerciseId] = .some(usual)
        return usual
    }
}

/// `AppEnvironment.usualRest`'s answers (nil ones too) for one `dataRevision`.
struct UsualRestMemo {
    var revision = -1
    var rests: [String: Int?] = [:]

    init(revision: Int = -1) { self.revision = revision }
}
