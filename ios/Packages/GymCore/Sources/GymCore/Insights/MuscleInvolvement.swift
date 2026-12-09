import Foundation

/// How hard an exercise works each muscle group, for recovery (owner, 2026-12-03: an upper day left arms and
/// shoulders as tired as the muscles trained). The library's secondary-muscle lists are too generous for that (a
/// shrug lists shoulders, a fly triceps, a shoulder press the upper back), and a custom exercise only knows its body
/// part (a leg press counted a third each for quads, hamstrings and glutes). So the exercise is read as a movement
/// pattern from its name and target, and each pattern has fixed weights: 1 for the prime mover, 0.5 for a synergist
/// that does real work (triceps in a press, biceps in a row; Pelland et al. 2024 count such indirect sets as half),
/// 0.25 for a helper. Exercises no pattern fits keep `MuscleTaxonomy.contributions`.
/// Keep in sync with `server/src/shared/involvement.ts` (shared fixture `fixtures/involvement.json`).
public enum MuscleInvolvement {
    public static func of(_ exercise: Exercise) -> [MuscleContribution] {
        guard exercise.mode != .cardio else { return [] }
        let fallback = MuscleTaxonomy.contributions(for: exercise)
        let primary = fallback.filter(\.isPrimary).map(\.group)
        guard let weights = pattern(name: exercise.name, primary: primary) else { return fallback }
        return weights.map { MuscleContribution(group: $0.0, weight: $0.1, isPrimary: $0.1 >= 1) }
    }

    /// A muscle counts toward the weekly sets from this weight up: a synergist's half set. Helpers (0.25) count nothing.
    public static let countedShare = 0.5

    /// What one hard set of the exercise adds to each muscle's weekly sets: a whole set for the prime mover, half for
    /// a synergist, nothing for a helper. The weekly list used the library's roles until 2026-12-09, when the owner's
    /// leg day (9 quad sets, 5 hamstring sets) showed quads 6 and hamstrings 9.5: the library lists hamstrings under
    /// a leg extension, a calf press and a hip adduction, has glutes as a Romanian deadlift's target, and his own
    /// pendulum squat and leg press, which know only "upper legs", gave a third each to quads, hamstrings and glutes.
    /// An exercise no pattern fits keeps its library roles, each of its primary groups included.
    public static func setShares(_ exercise: Exercise) -> [MuscleContribution] {
        of(exercise).filter { $0.isPrimary || $0.weight >= countedShare }
    }

    /// The name as lowercase words in singular ("Cable Pull-Downs" → " cable pull down "), padded for whole-word
    /// matching.
    static func words(_ name: String) -> String {
        let tokens = name.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map { token -> String in
            token.count > 3 && token.hasSuffix("s") && !token.hasSuffix("ss") ? String(token.dropLast()) : String(token)
        }
        return " " + tokens.joined(separator: " ") + " "
    }

    private static let legGroups: Set<MuscleGroup> = [.glutes, .quads, .hamstrings, .calves, .adductors, .abductors,
                                                      .lowerBack]

    // The rules, first match wins. `primary` is the library target's group, or a custom exercise's body-part groups.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    public static func pattern(name: String, primary: [MuscleGroup]) -> [(MuscleGroup, Double)]? {
        let text = words(name)
        func w(_ phrases: String...) -> Bool { phrases.contains { text.contains(" \($0) ") } }
        let only = primary.count == 1 ? primary.first : nil
        let groups = Set(primary)
        let legs = primary.isEmpty || !groups.isDisjoint(with: legGroups)
        let anyLeg = primary.count > 1 && groups.isSubset(of: legGroups)
        let anyArm = primary.count > 1 && groups.isSubset(of: [.biceps, .triceps])
        let back = primary.isEmpty || !groups.isDisjoint(with: [.lats, .upperBack])

        // A loaded carry is grip and traps work, whatever the library files it under (a farmer's walk is "quads").
        if w("farmer", "suitcase carry") { return [(.forearms, 1), (.traps, 0.5), (.abs, 0.25)] }

        // Legs and hips.
        if legs {
            if w("calf", "calve") || only == .calves { return [(.calves, 1)] }
            if w("leg curl", "hamstring curl", "ham curl") || ((only == .hamstrings || anyLeg) && w("curl")) {
                return [(.hamstrings, 1)]
            }
            if w("leg extension") || ((only == .quads || anyLeg) && w("extension")) { return [(.quads, 1)] }
            if w("adduction", "adductor") || only == .adductors { return [(.adductors, 1)] }
            if w("abduction", "abductor") || only == .abductors { return [(.abductors, 1), (.glutes, 0.25)] }
            if w("hip thrust", "thrust", "bridge", "kickback", "pull through", "donkey kick") {
                return [(.glutes, 1), (.hamstrings, 0.25)]
            }
            if w("romanian", "rdl", "stiff", "straight leg deadlift", "good morning") {
                return [(.hamstrings, 1), (.glutes, 0.5), (.lowerBack, 0.5)]
            }
            // The handles at the sides let the knees travel: the quads do real work (Swinton et al. 2011).
            if w("trap bar deadlift", "hex bar deadlift") {
                return [(.glutes, 1), (.quads, 0.5), (.hamstrings, 0.5), (.lowerBack, 0.5), (.traps, 0.25),
                        (.forearms, 0.25)]
            }
            if w("deadlift") {
                return [(.glutes, 1), (.hamstrings, 0.5), (.lowerBack, 0.5), (.quads, 0.25), (.traps, 0.25),
                        (.forearms, 0.25)]
            }
            if w("hyperextension", "back extension") || only == .lowerBack {
                return [(.lowerBack, 1), (.glutes, 0.5), (.hamstrings, 0.5)]
            }
            if w("squat", "leg press", "lunge", "step up", "hack", "split", "pistol")
                || ((anyLeg || only == .quads) && w("press")) {
                return [(.quads, 1), (.glutes, 0.5), (.adductors, 0.25)]
            }
            if only == .glutes { return [(.glutes, 1), (.hamstrings, 0.25)] }
            if only == .quads { return [(.quads, 1), (.glutes, 0.5)] }
            if only == .hamstrings { return [(.hamstrings, 1), (.glutes, 0.25)] }
        }

        // Shoulders and traps.
        if w("shrug") { return [(.traps, 1), (.forearms, 0.25)] }
        if w("upright row") { return [(.shoulders, 1), (.traps, 0.5), (.biceps, 0.25)] }
        if w("rear delt", "rear deltoid", "reverse fly", "reverse flye", "rear fly", "face pull", "rear lateral",
             "reverse pec deck") {
            return [(.shoulders, 1), (.upperBack, 0.5), (.traps, 0.25)]
        }
        if only == .shoulders {
            if w("raise") { return [(.shoulders, 1), (.traps, 0.25)] }
            if w("press", "arnold", "handstand", "pike") { return [(.shoulders, 1), (.triceps, 0.5), (.traps, 0.25)] }
            return [(.shoulders, 1)]
        }

        // Chest.
        if only == .chest {
            if w("fly", "flye", "flie", "crossover", "cross over", "pec deck") { return [(.chest, 1), (.shoulders, 0.25)] }
            if w("pullover") { return [(.chest, 1), (.lats, 0.5), (.triceps, 0.25)] }
            return [(.chest, 1), (.triceps, 0.5), (.shoulders, 0.5)]
        }

        // Back.
        if back {
            if w("pullover", "straight arm") { return [(.lats, 1), (.triceps, 0.25)] }
            if w("pulldown", "pull down", "pull up", "pullup", "chin up", "chinup", "chin", "muscle up")
                || (only == .lats && !w("row")) {
                return [(.lats, 1), (.biceps, 0.5), (.upperBack, 0.5), (.forearms, 0.25)]
            }
            if w("row") || only == .upperBack || primary.count > 1 {
                let main: [(MuscleGroup, Double)] = only == .lats ? [(.lats, 1), (.upperBack, 0.5)]
                    : [(.upperBack, 1), (.lats, 0.5)]
                return main + [(.biceps, 0.5), (.forearms, 0.25), (.traps, 0.25), (.shoulders, 0.25)]
            }
        }
        if only == .traps { return [(.traps, 1)] }

        // Arms.
        if only == .biceps || (anyArm && w("curl")) {
            return [(.biceps, 1), (.forearms, w("hammer", "reverse", "zottman") ? 0.5 : 0.25)]
        }
        if only == .triceps || (anyArm && w("tricep", "pushdown", "skull", "extension", "kickback", "dip", "jm")) {
            // A JM press bends at the elbow like a skull crusher: chest and shoulders only steady the bar.
            if w("jm") { return [(.triceps, 1), (.chest, 0.25), (.shoulders, 0.25)] }
            let pressing = w("dip", "bench", "push up", "pushup") || (w("press") && !w("french"))
            if pressing && !w("extension") { return [(.triceps, 1), (.chest, 0.5), (.shoulders, 0.5)] }
            return [(.triceps, 1)]
        }
        if only == .forearms { return [(.forearms, 1)] }
        if only == .abs { return [(.abs, 1)] }
        return nil
    }
}
