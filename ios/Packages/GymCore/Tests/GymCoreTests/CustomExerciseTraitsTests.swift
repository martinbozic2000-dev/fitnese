import Foundation
import Testing
@testable import GymCore

/// A custom exercise's muscle read from its name, on the owner's own custom exercises (his Motra import).
@Suite struct CustomExerciseTraitsTests {
    /// Every custom exercise his Motra import made, with what it should be filed under.
    static let owners: [(name: String, bodyPart: String, target: String)] = [
        ("Bayesian Cable Curl", "upper arms", "biceps"),
        ("Bird Dog", "waist", "abs"),
        ("Bodyweight Squat", "upper legs", "upper legs"),
        ("Box Jump", "upper legs", "upper legs"),
        ("Cable Bar Overhead Tricep Extension Low", "upper arms", "triceps"),
        ("Cable Chop", "waist", "abs"),
        ("Cable Hammer-Grip Wide Seated Row", "back", "back"),
        ("Cable Lat Pull Down Wide Hammer", "back", "lats"),
        ("Cable Pallof Hold", "waist", "abs"),
        ("Dumbbell Single-Arm Preacher Curl", "upper arms", "biceps"),
        ("Dumbbell Static Hold", "lower arms", "forearms"),
        ("Kettlebell Suitcase Hold", "lower arms", "forearms"),
        ("Machine Leg Press (Moving Chair)", "upper legs", "upper legs"),
        ("Machine Pendulum Squat", "upper legs", "upper legs"),
        ("Machine Row", "back", "back"),
        ("Machine Single-Leg Leg / Hamstring Curl", "upper legs", "hamstrings"),
        ("Machine T-Bar Row", "back", "back"),
        ("Machine Wide-Grip Row", "back", "back"),
        ("Sled Push", "upper legs", "upper legs"),
        ("Smith Machine JM Press", "upper arms", "triceps"),
        ("Trap Bar Shrug", "back", "traps"),
        ("Wall Sit", "upper legs", "quads"),
    ]

    @Test func hisCustomExercisesAreFiledUnderTheMuscleTheyTrain() {
        for exercise in Self.owners {
            let muscles = CustomExerciseTraits.muscles(for: exercise.name)
            #expect(muscles.bodyPart == exercise.bodyPart, "\(exercise.name)")
            #expect(muscles.target == exercise.target, "\(exercise.name)")
        }
    }

    /// As the import stored them (body part from one keyword, the same again as target), corrected in place.
    @Test func theOnesTheImportGuessedWrongAreCorrectedAndTheRestLeftAlone() {
        var changed: [String] = []
        for exercise in Self.owners {
            let guess = CustomExerciseTraits.keywordBodyPart(for: exercise.name)
            let refined = CustomExerciseTraits.refined(name: exercise.name, bodyPart: guess, target: guess)
            if let refined {
                changed.append(exercise.name)
                #expect(refined.bodyPart == exercise.bodyPart, "\(exercise.name)")
                #expect(refined.target == exercise.target, "\(exercise.name)")
                // Once corrected it is never touched again.
                #expect(CustomExerciseTraits.refined(name: exercise.name, bodyPart: refined.bodyPart,
                                                     target: refined.target) == nil, "\(exercise.name)")
            } else {
                #expect(guess == exercise.bodyPart, "\(exercise.name)")
                #expect(guess == exercise.target, "\(exercise.name)")
            }
        }
        #expect(changed == [
            "Bayesian Cable Curl", "Bird Dog", "Box Jump", "Cable Bar Overhead Tricep Extension Low", "Cable Chop",
            "Cable Lat Pull Down Wide Hammer", "Cable Pallof Hold", "Dumbbell Single-Arm Preacher Curl",
            "Dumbbell Static Hold", "Kettlebell Suitcase Hold", "Machine Single-Leg Leg / Hamstring Curl", "Sled Push",
            "Smith Machine JM Press", "Trap Bar Shrug", "Wall Sit",
        ])
    }

    @Test func theImportsOldGuessesAreStillRecognised() {
        // What the keyword table gave, wrong ones included: the correction keys on these.
        #expect(CustomExerciseTraits.keywordBodyPart(for: "Smith Machine JM Press") == "chest")
        #expect(CustomExerciseTraits.keywordBodyPart(for: "Machine Single-Leg Leg / Hamstring Curl") == "upper arms")
        #expect(CustomExerciseTraits.keywordBodyPart(for: "Sled Push") == "chest")
        #expect(CustomExerciseTraits.keywordBodyPart(for: "Trap Bar Shrug") == "waist")
        #expect(CustomExerciseTraits.keywordBodyPart(for: "Handle Band Row") == "back")
        #expect(CustomExerciseTraits.keywordBodyPart(for: "Prone T's") == "waist")
    }

    @Test func aBodyPartTheOwnerPickedIsNeverMoved() {
        // Made in the app as "shoulders" although the name reads as triceps: his choice stands.
        #expect(CustomExerciseTraits.refined(name: "Landmine JM Press", bodyPart: "shoulders", target: "shoulders")
                == nil)
        // Picked "upper arms" himself: only the muscle inside it is filled in.
        #expect(CustomExerciseTraits.refined(name: "Spider Curl", bodyPart: "upper arms", target: "upper arms")
                == CustomExerciseTraits.Muscles(bodyPart: "upper arms", target: "biceps"))
        // A target that isn't the body part was set on purpose.
        #expect(CustomExerciseTraits.refined(name: "Spider Curl", bodyPart: "upper arms", target: "forearms") == nil)
        #expect(CustomExerciseTraits.refined(name: "Morning Run", bodyPart: "cardio", target: "cardio") == nil)
    }

    @Test func theNewExerciseFormKeepsThePickedBodyPart() {
        #expect(CustomExerciseTraits.target(for: "Spider Curl", bodyPart: "upper arms") == "biceps")
        #expect(CustomExerciseTraits.target(for: "Spider Curl", bodyPart: "back") == "back")
        #expect(CustomExerciseTraits.target(for: "My Thing", bodyPart: "chest") == "chest")
    }

    @Test(arguments: [
        ("Seated Leg Curl", "hamstrings"), ("Wrist Curl", "forearms"), ("EZ Bar Curls", "biceps"),
        ("Rope Face Pull", "delts"), ("Lat Raise", "delts"), ("Cable Upright Row", "delts"),
        ("Hanging Leg Raise", "abs"), ("Hollow Hold", "abs"), ("Weighted Pull-Ups", "lats"),
        ("Assisted Dips", "triceps"), ("Triceps Push-Down", "triceps"), ("Barbell Hip Thrust", "glutes"),
        ("Seated Calf Raise", "calves"), ("45° Back Extension", "spine"), ("DB Shrugs", "traps"),
    ])
    func aNameThatSaysItsMuscle(name: String, target: String) {
        #expect(CustomExerciseTraits.named(in: name)?.target == target)
    }

    @Test(arguments: ["Machine Wide-Grip Row", "Close-Grip Pulldown Thing"])
    func gripSaysHowTheBarIsHeldNotWhatIsTrained(name: String) {
        #expect(CustomExerciseTraits.named(in: name)?.target != "forearms")
    }

    @Test func everyTargetIsOneTheMuscleTablesKnow() {
        for exercise in Self.owners where exercise.target != exercise.bodyPart {
            #expect(!MuscleTaxonomy.groups(forTarget: exercise.target).isEmpty, "\(exercise.target)")
        }
        #expect(MuscleTaxonomy.groups(forTarget: "spine") == [.lowerBack])
        #expect(MuscleTaxonomy.groups(forTarget: "delts") == [.shoulders])
    }
}

/// The owner's arms-and-shoulders routine (2026-12-04): its figure coloured the chest, because the import had filed
/// "Smith Machine JM Press" under chest.
@Suite struct ArmsAndShouldersRoutineMuscleTests {
    static func library(jmPress: Exercise) -> [String: Exercise] {
        let all = [
            Exercise(id: "0592", name: "lever preacher curl", bodyPart: "upper arms", equipment: "leverage machine",
                     target: "biceps", secondary: ["forearms"]),
            jmPress,
            Exercise(id: "0165", name: "cable hammer curl (with rope)", bodyPart: "upper arms", equipment: "cable",
                     target: "biceps", secondary: ["forearms"]),
            Exercise(id: "0241", name: "cable triceps pushdown (v-bar)", bodyPart: "upper arms", equipment: "cable",
                     target: "triceps", secondary: ["forearms"]),
            Exercise(id: "0192", name: "cable one arm lateral raise", bodyPart: "shoulders", equipment: "cable",
                     target: "delts", secondary: ["traps", "triceps"]),
            Exercise(id: "0203", name: "cable rear delt row (with rope)", bodyPart: "shoulders", equipment: "cable",
                     target: "delts", secondary: ["trapezius", "rhomboids", "biceps"]),
        ]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    static func jmPress(bodyPart: String, target: String) -> Exercise {
        Exercise(id: "custom-jm", name: "Smith Machine JM Press", bodyPart: bodyPart, equipment: "smith machine",
                 target: target, isCustom: true, mode: .reps)
    }

    static func routine() -> Routine {
        Routine(name: "roke rame", exercises: ["0592", "custom-jm", "0165", "0241", "0192", "0203"].map {
            RoutineExercise(exerciseId: $0, sets: 2, reps: 10)
        })
    }

    @Test func asImportedItShowedTheChest() {
        let library = Self.library(jmPress: Self.jmPress(bodyPart: "chest", target: "chest"))
        #expect(RoutineSummary.muscles(Self.routine()) { library[$0] }.primary == [.chest, .shoulders, .biceps, .triceps])
    }

    @Test func correctedItShowsArmsAndShouldersOnly() {
        let fixed = CustomExerciseTraits.refined(name: "Smith Machine JM Press", bodyPart: "chest", target: "chest")
        let library = Self.library(jmPress: Self.jmPress(bodyPart: fixed?.bodyPart ?? "", target: fixed?.target ?? ""))
        let muscles = RoutineSummary.muscles(Self.routine()) { library[$0] }
        #expect(muscles.primary == [.shoulders, .biceps, .triceps])
        #expect(!muscles.secondary.contains(.chest))
        // The helpers the library lists for the rear-delt row and the lateral raise stay: they are real.
        #expect(muscles.secondary == [.forearms, .traps, .upperBack])
    }

    @Test func recoveryCountsTheJMPressForTheTricepsToo() {
        let before = MuscleInvolvement.of(Self.jmPress(bodyPart: "chest", target: "chest"))
        #expect(before.first { $0.isPrimary }?.group == .chest)
        let after = MuscleInvolvement.of(Self.jmPress(bodyPart: "upper arms", target: "triceps"))
        #expect(after.filter(\.isPrimary).map(\.group) == [.triceps])
        // And a hamstring curl no longer counts as biceps.
        let curl = Exercise(id: "custom-curl", name: "Machine Single-Leg Leg / Hamstring Curl", bodyPart: "upper legs",
                            equipment: "leverage machine", target: "hamstrings", isCustom: true, mode: .reps)
        #expect(MuscleInvolvement.of(curl).map(\.group) == [.hamstrings])
        let asImported = Exercise(id: "custom-curl", name: "Machine Single-Leg Leg / Hamstring Curl",
                                  bodyPart: "upper arms", equipment: "leverage machine", target: "upper arms",
                                  isCustom: true, mode: .reps)
        #expect(MuscleInvolvement.of(asImported).first?.group == .biceps)
    }
}
