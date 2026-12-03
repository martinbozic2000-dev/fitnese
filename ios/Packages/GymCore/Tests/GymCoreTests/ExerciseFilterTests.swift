import Foundation
import Testing
@testable import GymCore

struct ExerciseFilterTests {
    private func ex(_ id: String, _ equipment: String, target: String, secondary: [String] = [],
                    bodyPart: String = "upper arms") -> Exercise {
        Exercise(id: id, name: id, bodyPart: bodyPart, equipment: equipment, target: target, secondary: secondary)
    }

    @Test func gearGroupsTheLibrarysEquipment() {
        #expect(ExerciseGear.of("cable") == .cable)
        #expect(ExerciseGear.of("leverage machine") == .machine)
        #expect(ExerciseGear.of("smith machine") == .machine)
        #expect(ExerciseGear.of("sled machine") == .machine)
        #expect(ExerciseGear.of("barbell") == .barbell)
        #expect(ExerciseGear.of("ez barbell") == .barbell)
        #expect(ExerciseGear.of("olympic barbell") == .barbell)
        #expect(ExerciseGear.of("trap bar") == .barbell)
        #expect(ExerciseGear.of("dumbbell") == .dumbbell)
        #expect(ExerciseGear.of("body weight") == .bodyweight)
        #expect(ExerciseGear.of("weighted") == .bodyweight)
        #expect(ExerciseGear.of("assisted") == .bodyweight)
        #expect(ExerciseGear.of("band") == .band)
        #expect(ExerciseGear.of("resistance band") == .band)
        #expect(ExerciseGear.of("kettlebell") == .kettlebell)
        #expect(ExerciseGear.of("stability ball") == .other)
        #expect(ExerciseGear.of("skierg machine") == .other)
        #expect(ExerciseGear.of("stationary bike") == .other)
        #expect(ExerciseGear.of("Leverage Machine") == .machine)
    }

    @Test func bicepsThenCablesListsOnlyCableCurls() {
        let cableCurl = ex("cable curl", "cable", target: "biceps")
        let dbCurl = ex("dumbbell curl", "dumbbell", target: "biceps")
        let machineCurl = ex("machine curl", "leverage machine", target: "biceps")
        let cableRow = ex("cable row", "cable", target: "upper back", secondary: ["biceps"], bodyPart: "back")
        let all = [cableCurl, dbCurl, machineCurl, cableRow]
        #expect(ExerciseFilter.apply(all, muscle: .biceps, gear: nil).map(\.id) == ["cable curl", "dumbbell curl", "machine curl"])
        #expect(ExerciseFilter.apply(all, muscle: .biceps, gear: .cable).map(\.id) == ["cable curl"])
        #expect(ExerciseFilter.apply(all, muscle: nil, gear: .cable).map(\.id) == ["cable curl", "cable row"])
        #expect(ExerciseFilter.apply(all, muscle: nil, gear: nil).count == 4)
        #expect(ExerciseFilter.apply(all, muscle: .triceps, gear: nil).isEmpty)
    }

    @Test func customExercisesFilterByTheirBodyPart() {
        let custom = ex("custom press", "leverage machine", target: "upper legs", bodyPart: "upper legs")
        #expect(ExerciseFilter.primaryGroups(custom) == [.quads, .hamstrings, .glutes])
        #expect(ExerciseFilter.matches(custom, muscle: .quads, gear: .machine))
        #expect(!ExerciseFilter.matches(custom, muscle: .quads, gear: .cable))
    }

    @Test func countsPerMuscleAndGear() {
        let all = [ex("a", "cable", target: "biceps"), ex("b", "dumbbell", target: "biceps"),
                   ex("c", "cable", target: "triceps")]
        let counts = ExerciseFilter.counts(all)
        #expect(counts.muscles[.biceps] == 2)
        #expect(counts.muscles[.triceps] == 1)
        #expect(counts.gear[.cable] == 2)
        #expect(counts.gear[.barbell] == nil)
    }
}
