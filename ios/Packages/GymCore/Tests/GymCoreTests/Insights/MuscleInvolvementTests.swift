import Foundation
import Testing
@testable import GymCore

struct MuscleInvolvementTests {
    private func of(_ name: String, target: String, bodyPart: String = "", secondary: [String] = []) -> [String] {
        let ex = Exercise(id: name, name: name, bodyPart: bodyPart, equipment: "", target: target, secondary: secondary)
        return MuscleInvolvement.of(ex).map { "\($0.group.rawValue) \(WeeklySets.format($0.weight * 100))" }
    }

    @Test func wordsAreLowercaseSingularAndWhole() {
        #expect(MuscleInvolvement.words("Cable Pull-Downs (v. 2)") == " cable pull down v 2 ")
        #expect(MuscleInvolvement.words("Bench Press") == " bench press ") // "press" keeps its s
        #expect(MuscleInvolvement.words("narrow rows") == " narrow row ")
    }

    @Test func theLibrarysGenerousSecondariesAreCutToTheMuscleThatWork() {
        // The owner's upper day: a shrug doesn't train shoulders, a fly doesn't train triceps, a shoulder press
        // doesn't train the upper back.
        #expect(of("dumbbell shrug", target: "traps", secondary: ["shoulders"]) == ["traps 100", "forearms 25"])
        #expect(of("cable low fly", target: "pectorals", secondary: ["deltoids", "triceps"])
            == ["chest 100", "shoulders 25"])
        #expect(of("dumbbell seated shoulder press", target: "delts", secondary: ["triceps", "upper back"])
            == ["shoulders 100", "triceps 50", "traps 25"])
        #expect(of("smith bench press", target: "pectorals", secondary: ["triceps", "shoulders"])
            == ["chest 100", "triceps 50", "shoulders 50"])
        #expect(of("pull-up", target: "lats", secondary: ["biceps", "forearms"])
            == ["lats 100", "biceps 50", "upper_back 50", "forearms 25"])
        #expect(of("cable seated one arm alternate row", target: "upper back", secondary: ["biceps", "forearms"])
            == ["upper_back 100", "lats 50", "biceps 50", "forearms 25", "traps 25", "shoulders 25"])
        #expect(of("cable rear delt row (with rope)", target: "delts") == ["shoulders 100", "upper_back 50", "traps 25"])
        #expect(of("dumbbell lateral raise", target: "delts", secondary: ["traps"]) == ["shoulders 100", "traps 25"])
    }

    @Test func armsAndIsolation() {
        #expect(of("ez barbell close grip preacher curl", target: "biceps") == ["biceps 100", "forearms 25"])
        #expect(of("dumbbell hammer curl", target: "biceps") == ["biceps 100", "forearms 50"])
        #expect(of("cable pushdown", target: "triceps", secondary: ["forearms"]) == ["triceps 100"])
        #expect(of("barbell lying triceps extension skull crusher", target: "triceps", secondary: ["shoulders"])
            == ["triceps 100"])
        #expect(of("triceps dip", target: "triceps") == ["triceps 100", "chest 50", "shoulders 50"])
        #expect(of("barbell close-grip bench press", target: "triceps") == ["triceps 100", "chest 50", "shoulders 50"])
    }

    @Test func legs() {
        // The library files a squat under glutes: its quads are the prime mover.
        #expect(of("barbell full squat", target: "glutes", secondary: ["quadriceps", "hamstrings", "calves", "core"])
            == ["quads 100", "glutes 50", "adductors 25"])
        #expect(of("barbell romanian deadlift", target: "glutes") == ["hamstrings 100", "glutes 50", "lower_back 50"])
        #expect(of("lever seated leg curl", target: "hamstrings", secondary: ["calves"]) == ["hamstrings 100"])
        #expect(of("lever leg extension", target: "quads") == ["quads 100"])
        #expect(of("sled calf press on leg press", target: "calves", secondary: ["hamstrings", "quadriceps"])
            == ["calves 100"])
        #expect(of("lever seated hip adduction", target: "adductors") == ["adductors 100"])
        #expect(of("barbell glute bridge", target: "glutes") == ["glutes 100", "hamstrings 25"])
        #expect(of("hyperextension", target: "spine") == ["lower_back 100", "glutes 50", "hamstrings 50"])
    }

    @Test func customExercisesAreReadFromTheirName() {
        // A custom exercise only knows its body part: "upper legs" used to count a third each.
        #expect(of("Machine Pendulum Squat", target: "upper legs", bodyPart: "upper legs")
            == ["quads 100", "glutes 50", "adductors 25"])
        #expect(of("Machine Leg Press (Moving Chair)", target: "upper legs", bodyPart: "upper legs")
            == ["quads 100", "glutes 50", "adductors 25"])
        #expect(of("Machine Single-Leg Leg / Hamstring Curl", target: "upper legs", bodyPart: "upper legs")
            == ["hamstrings 100"])
        #expect(of("Machine Wide-Grip Row", target: "back", bodyPart: "back")
            == ["upper_back 100", "lats 50", "biceps 50", "forearms 25", "traps 25", "shoulders 25"])
        #expect(of("My Cable Curl", target: "upper arms", bodyPart: "upper arms") == ["biceps 100", "forearms 25"])
        #expect(of("Rope Pushdown", target: "upper arms", bodyPart: "upper arms") == ["triceps 100"])
        // No pattern: the body part's groups, as before.
        #expect(of("Mystery Machine", target: "upper arms", bodyPart: "upper arms") == ["biceps 50", "triceps 50"])
    }

    @Test func cardioWorksNothing() {
        let run = Exercise(id: "run", name: "run", bodyPart: "cardio", equipment: "", target: "cardiovascular system")
        #expect(MuscleInvolvement.of(run).isEmpty)
    }

    @Test func carriesTrapBarDeadliftsAndJMPresses() {
        // The library files a farmer's walk under quads; it is grip and traps work.
        #expect(of("farmers walk", target: "quads", bodyPart: "upper legs", secondary: ["calves", "forearms", "core"])
            == ["forearms 100", "traps 50", "abs 25"])
        #expect(of("trap bar deadlift", target: "glutes", secondary: ["hamstrings", "quadriceps", "lower back"])
            == ["glutes 100", "quads 50", "hamstrings 50", "lower_back 50", "traps 25", "forearms 25"])
        #expect(of("barbell deadlift", target: "glutes")
            == ["glutes 100", "hamstrings 50", "lower_back 50", "quads 25", "traps 25", "forearms 25"])
        // A JM press is triceps work; a close-grip bench still presses.
        #expect(of("Smith Machine JM Press", target: "triceps", bodyPart: "upper arms")
            == ["triceps 100", "chest 25", "shoulders 25"])
        #expect(of("Smith Machine JM Press", target: "upper arms", bodyPart: "upper arms")
            == ["triceps 100", "chest 25", "shoulders 25"])
    }

    @Test func setSharesKeepThePrimeMoverAndSynergistsAndDropHelpers() {
        func shares(_ name: String, target: String, bodyPart: String = "", secondary: [String] = []) -> [String] {
            let ex = Exercise(id: name, name: name, bodyPart: bodyPart, equipment: "", target: target,
                              secondary: secondary)
            return MuscleInvolvement.setShares(ex).map { "\($0.group.rawValue) \(WeeklySets.format($0.weight * 100))" }
        }
        #expect(shares("pull-up", target: "lats", secondary: ["biceps", "forearms"])
            == ["lats 100", "biceps 50", "upper_back 50"])
        #expect(shares("cable low fly", target: "pectorals", secondary: ["deltoids", "triceps"]) == ["chest 100"])
        #expect(shares("lever leg extension", target: "quads", secondary: ["hamstrings"]) == ["quads 100"])
        #expect(shares("barbell romanian deadlift", target: "glutes", secondary: ["hamstrings", "lower back"])
            == ["hamstrings 100", "glutes 50", "lower_back 50"])
        #expect(shares("Machine Pendulum Squat", target: "upper legs", bodyPart: "upper legs")
            == ["quads 100", "glutes 50"])
        // No pattern: every primary group keeps its share of the set, however small.
        #expect(shares("Box Jump", target: "upper legs", bodyPart: "upper legs")
            == ["quads 33.3", "hamstrings 33.3", "glutes 33.3"])
        #expect(shares("Mystery Machine", target: "upper arms", bodyPart: "upper arms") == ["biceps 50", "triceps 50"])
    }

    @Test func weeklySetsAndRecoveryBothReadTheMovement() {
        let shrug = Exercise(id: "shrug", name: "dumbbell shrug", bodyPart: "back", equipment: "dumbbell",
                             target: "traps", secondary: ["shoulders"])
        let w = Workout(startedAt: Date(timeIntervalSince1970: 0), name: "W", entries: [
            WorkoutEntry(exerciseId: "shrug", sets: InsightsFixture.sets(3, rir: 1)),
        ])
        let loads = MuscleLoads.of(w) { _ in shrug }
        #expect(loads[.traps] == MuscleLoads.Load(sets: 3, load: 3))
        #expect(loads[.shoulders] == nil) // the library lists shoulders under a shrug: no set, no load
        #expect(loads[.forearms] == MuscleLoads.Load(sets: 0, load: 0.75)) // a helper tires, but counts no set
    }
}
