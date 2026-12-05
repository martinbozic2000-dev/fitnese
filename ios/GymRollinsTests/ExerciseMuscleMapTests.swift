import GymCore
import Testing
@testable import GymRollins

@Suite struct ExerciseMuscleMapTests {
    private let bench = Exercise(id: "0025", name: "barbell bench press", bodyPart: "chest", equipment: "barbell",
                                 target: "pectorals", secondary: ["triceps", "shoulders"])
    private let curl = Exercise(id: "c", name: "dumbbell curl", bodyPart: "upper arms", equipment: "dumbbell",
                                target: "biceps")

    @Test func rolesFollowTheRecoveryWeights() {
        let contributions = MuscleInvolvement.of(bench)
        #expect(MuscleRole.of(.chest, in: contributions) == .target)
        #expect(MuscleRole.of(.triceps, in: contributions) == .secondary)
        #expect(MuscleRole.of(.shoulders, in: contributions) == .secondary)
        #expect(MuscleRole.of(.quads, in: contributions) == .none)
        #expect(MuscleRole.of(.forearms, in: MuscleInvolvement.of(curl)) == .helper)
    }

    @Test func cardioWorksNoGroup() {
        let run = Exercise(id: "r", name: "run", bodyPart: "cardio", equipment: "body weight",
                           target: "cardiovascular system", mode: .cardio)
        #expect(MuscleInvolvement.of(run).isEmpty)
    }

    @Test func theKeyShowsOnlyTheRolesTheMapUses() {
        #expect(ExerciseMuscleMap.keyRoles(MuscleInvolvement.of(bench)) == [.target, .secondary])
        #expect(ExerciseMuscleMap.keyRoles(MuscleInvolvement.of(curl)) == [.target, .helper])
        #expect(ExerciseMuscleMap.keyRoles([]) == [])
    }

    @Test func sharesSplitTheTotalWeight() {
        let shares = ExerciseMuscleMap.shares(MuscleInvolvement.of(bench))
        #expect(shares.map(\.group) == [.chest, .triceps, .shoulders])
        #expect(shares.map(\.percent) == [50, 25, 25])
        #expect(ExerciseMuscleMap.shares(MuscleInvolvement.of(curl)).map(\.percent) == [80, 20])
        #expect(ExerciseMuscleMap.shares([]).isEmpty)
    }

    @Test func labelNamesTargetThenTheRest() {
        #expect(ExerciseMuscleMap.label(MuscleInvolvement.of(bench)) == "Dela prsa; pomagajo tudi triceps, rame")
        #expect(ExerciseMuscleMap.label([MuscleContribution(group: .biceps, weight: 1, isPrimary: true)])
                == "Dela biceps")
    }
}
