import Foundation
import Testing
@testable import GymCore

/// The muscle figure of the owner's own four routines (2026-12-04), with the library's data for each exercise and
/// his custom exercises as the app stores them.
@Suite struct RoutineMusclesTests {
    static func lib(_ id: String, _ name: String, _ bodyPart: String, _ target: String, _ secondary: [String]) -> Exercise {
        Exercise(id: id, name: name, bodyPart: bodyPart, equipment: "", target: target, secondary: secondary)
    }

    static func custom(_ id: String, _ name: String, _ bodyPart: String, _ target: String) -> Exercise {
        Exercise(id: id, name: name, bodyPart: bodyPart, equipment: "", target: target, isCustom: true, mode: .reps)
    }

    static let library: [String: Exercise] = Dictionary(uniqueKeysWithValues: [
        lib("0748", "smith bench press", "chest", "pectorals", ["triceps", "shoulders"]),
        lib("0652", "pull-up", "back", "lats", ["biceps", "forearms"]),
        lib("0179", "cable low fly", "chest", "pectorals", ["deltoids", "triceps"]),
        lib("0214", "cable seated one arm alternate row", "back", "upper back", ["biceps", "forearms"]),
        lib("0405", "dumbbell seated shoulder press", "shoulders", "delts", ["triceps", "upper back"]),
        lib("0757", "smith incline bench press", "chest", "pectorals", ["shoulders", "triceps"]),
        lib("0198", "cable pulldown", "back", "lats", ["biceps", "forearms"]),
        lib("0577", "lever chest press", "chest", "pectorals", ["triceps", "shoulders"]),
        lib("1350", "lever seated row", "back", "upper back", ["biceps", "forearms"]),
        lib("0192", "cable one arm lateral raise", "shoulders", "delts", ["traps", "triceps"]),
        lib("0203", "cable rear delt row (with rope)", "shoulders", "delts", ["trapezius", "rhomboids", "biceps"]),
        lib("0085", "barbell romanian deadlift", "upper legs", "glutes", ["hamstrings", "lower back"]),
        lib("1391", "sled calf press on leg press", "lower legs", "calves", ["hamstrings", "quadriceps"]),
        lib("0592", "lever preacher curl", "upper arms", "biceps", ["forearms"]),
        lib("0241", "cable triceps pushdown (v-bar)", "upper arms", "triceps", ["forearms"]),
        lib("1452", "lever seated crunch", "waist", "abs", ["obliques"]),
        lib("0165", "cable hammer curl (with rope)", "upper arms", "biceps", ["forearms"]),
        custom("c-squat", "Machine Pendulum Squat", "upper legs", "upper legs"),
        custom("c-press", "Machine Leg Press (Moving Chair)", "upper legs", "upper legs"),
        custom("c-jm", "Smith Machine JM Press", "upper arms", "triceps"),
    ].map { ($0.id, $0) })

    static func muscles(_ items: [(String, Int)]) -> (primary: Set<MuscleGroup>, secondary: Set<MuscleGroup>) {
        let routine = Routine(name: "r", exercises: items.map { RoutineExercise(exerciseId: $0.0, sets: $0.1, reps: 10) })
        return RoutineSummary.muscles(routine) { library[$0] }
    }

    @Test func armsAndShouldersShowsArmsAndShoulders() {
        let muscles = Self.muscles([("0592", 2), ("c-jm", 2), ("0165", 3), ("0241", 3), ("0192", 2), ("0203", 2)])
        #expect(muscles.primary == [.biceps, .triceps, .shoulders])
        // Forearms help in five sets of curls. The upper back (two sets of rear-delt rows), the chest (two of JM
        // press) and the traps do a fifth of what the arms do: not shown.
        #expect(muscles.secondary == [.forearms])
    }

    @Test func upperShowsChestBackAndShouldersWithTheArmsHelping() {
        let muscles = Self.muscles([("0748", 3), ("0652", 3), ("0179", 3), ("0214", 3), ("0405", 3)])
        #expect(muscles.primary == [.chest, .lats, .upperBack, .shoulders])
        #expect(muscles.secondary == [.triceps, .biceps])
    }

    @Test func theSecondUpperDayToo() {
        let muscles = Self.muscles([("0757", 2), ("0198", 3), ("0577", 3), ("1350", 2), ("0192", 2), ("0203", 2)])
        #expect(muscles.primary == [.chest, .lats, .upperBack, .shoulders])
        #expect(muscles.secondary == [.triceps, .biceps])
    }

    @Test func legsShowQuadsNotGlutesAsTheMainMuscle() {
        let muscles = Self.muscles([("c-squat", 3), ("0085", 2), ("c-press", 2), ("1391", 3), ("0592", 2), ("0241", 3),
                                    ("1452", 2)])
        // The library files a Romanian deadlift under glutes and his two custom machines under "upper legs".
        #expect(muscles.primary == [.quads, .hamstrings, .calves, .biceps, .triceps, .abs])
        #expect(muscles.secondary == [.glutes])
    }

    @Test func aHelperNeedsAThirdOfTheTopMusclesWork() {
        // Six sets of bench: triceps and shoulders at half each are helpers.
        #expect(Self.muscles([("0748", 6)]).secondary == [.triceps, .shoulders])
        // Add ten sets of curls and they still are (3 of 10); at twelve they fall below 30 %.
        #expect(Self.muscles([("0748", 6), ("0592", 10)]).secondary == [.triceps, .shoulders])
        #expect(Self.muscles([("0748", 6), ("0592", 12)]).secondary == [])
        #expect(Self.muscles([("0748", 6), ("0592", 12)]).primary == [.chest, .biceps])
    }

    @Test func nothingKnownShowsNothing() {
        let muscles = Self.muscles([("nope", 3)])
        #expect(muscles.primary.isEmpty)
        #expect(muscles.secondary.isEmpty)
    }
}
