import Foundation

/// The body part and target muscle of a custom exercise, read from its name. A custom exercise stores only a body
/// part and a target (no secondary muscles), and the import used to guess the body part from one keyword and store
/// it as the target too: "Smith Machine JM Press" became chest, "Machine Single-Leg Leg / Hamstring Curl" upper
/// arms, "Sled Push" chest, "Trap Bar Shrug" waist (owner, 2026-12-04: his arms-and-shoulders routine showed chest).
/// The workout's muscle figure, the recovery and the server's insights all read that target, so a wrong guess shows
/// in every one of them. Here a name that says which muscle moves gets that muscle; any other keeps the keyword's
/// body part.
public enum CustomExerciseTraits {
    public struct Muscles: Equatable, Sendable {
        /// One of the library's body parts ("upper arms").
        public let bodyPart: String
        /// A library target ("triceps"), or the body part again when the name doesn't say more.
        public let target: String

        public init(bodyPart: String, target: String) {
            self.bodyPart = bodyPart
            self.target = target
        }
    }

    /// The import's first keyword table, as it was: `refined` corrects a body part only while it is still this guess.
    private static let bodyPartKeywords: [(String, String)] = [
        ("calf", "lower legs"), ("curl", "upper arms"), ("tricep", "upper arms"), ("dip", "upper arms"),
        ("row", "back"), ("pulldown", "back"), ("pull", "back"), ("superman", "back"),
        ("squat", "upper legs"), ("lunge", "upper legs"), ("glute", "upper legs"), ("hip", "upper legs"),
        ("clam", "upper legs"), ("kickback", "upper legs"), ("deadlift", "upper legs"), ("leg", "upper legs"),
        ("shoulder", "shoulders"), ("raise", "shoulders"), ("delt", "shoulders"), ("halo", "shoulders"),
        ("fly", "chest"), ("push", "chest"), ("press", "chest"),
        ("crunch", "waist"), ("twist", "waist"), ("plank", "waist"), ("toe", "waist"),
    ]

    /// Names that say which muscle moves, first match wins. Whole words in singular (`MuscleInvolvement.words`).
    /// The order matters: a leg curl is not a curl, a wrist curl is not a biceps curl, a Pallof hold is not a grip
    /// hold, a face pull is not a back pull. "Grip" is deliberately not a word here: it names how a bar is held
    /// ("Machine Wide-Grip Row"), far more often than what is trained.
    private static let rules: [([String], Muscles)] = [
        (["leg curl", "hamstring curl", "ham curl", "hamstring", "nordic"],
         Muscles(bodyPart: "upper legs", target: "hamstrings")),
        (["leg extension", "wall sit", "sissy squat"], Muscles(bodyPart: "upper legs", target: "quads")),
        (["calf", "calve"], Muscles(bodyPart: "lower legs", target: "calves")),
        (["hip thrust", "glute bridge", "glute kickback", "glute"], Muscles(bodyPart: "upper legs", target: "glutes")),
        (["romanian", "rdl", "stiff leg", "good morning"], Muscles(bodyPart: "upper legs", target: "hamstrings")),
        (["pallof", "plank", "crunch", "chop", "twist", "bird dog", "sit up", "situp", "ab wheel", "rollout",
          "sit ups", "leg raise", "knee raise", "dead bug", "hollow"], Muscles(bodyPart: "waist", target: "abs")),
        (["back extension", "hyperextension", "superman"], Muscles(bodyPart: "back", target: "spine")),
        (["shrug"], Muscles(bodyPart: "back", target: "traps")),
        (["face pull", "rear delt", "rear deltoid", "reverse fly", "rear fly", "lateral raise", "lat raise",
          "front raise", "upright row", "overhead press", "military press", "shoulder press", "arnold"],
         Muscles(bodyPart: "shoulders", target: "delts")),
        (["jm press", "jm bench", "skull crusher", "skullcrusher", "skull", "tricep", "pushdown", "push down",
          "pressdown", "press down", "close grip bench", "close grip press", "french press", "dip"],
         Muscles(bodyPart: "upper arms", target: "triceps")),
        (["wrist", "forearm", "farmer", "suitcase", "static hold", "dead hang"],
         Muscles(bodyPart: "lower arms", target: "forearms")),
        (["curl"], Muscles(bodyPart: "upper arms", target: "biceps")),
        (["pulldown", "pull down", "pull up", "pull ups", "pullup", "chin up", "chin ups", "chinup", "lat"],
         Muscles(bodyPart: "back", target: "lats")),
        // Whole-leg work the keyword table read as chest or waist; no single muscle, so the body part is the target.
        (["sled", "prowler", "jump", "step up", "step ups"], Muscles(bodyPart: "upper legs", target: "upper legs")),
    ]

    /// The body part the import's keyword table gives a name ("waist" when no keyword fits).
    public static func keywordBodyPart(for name: String) -> String {
        let normalized = " " + ExerciseMatcher.normalize(name) + " "
        return bodyPartKeywords.first { normalized.contains(" " + $0.0) }?.1 ?? "waist"
    }

    /// The muscle a name says it works, or nil when it doesn't say.
    public static func named(in name: String) -> Muscles? {
        let text = MuscleInvolvement.words(name)
        return rules.first { $0.0.contains { text.contains(" \($0) ") } }?.1
    }

    /// What a new custom exercise made from a name alone gets (an import).
    public static func muscles(for name: String) -> Muscles {
        if let named = named(in: name) { return named }
        let bodyPart = keywordBodyPart(for: name)
        return Muscles(bodyPart: bodyPart, target: bodyPart)
    }

    /// The target for a custom exercise whose body part the owner picked himself: the name's muscle when it lies in
    /// that body part, else the body part.
    public static func target(for name: String, bodyPart: String) -> String {
        guard let named = named(in: name), same(named.bodyPart, bodyPart) else { return bodyPart }
        return named.target
    }

    /// What a stored custom exercise should become, or nil to leave it alone. Only one whose target is still its
    /// body part is touched (nobody chose a muscle for it). Its muscle is set when the name says one inside the same
    /// body part; its body part is corrected too only while it is still the keyword table's guess for the name,
    /// never one the owner picked.
    public static func refined(name: String, bodyPart: String, target: String) -> Muscles? {
        guard same(target, bodyPart), let named = named(in: name) else { return nil }
        guard same(named.bodyPart, bodyPart) || same(bodyPart, keywordBodyPart(for: name)) else { return nil }
        if same(named.bodyPart, bodyPart), same(named.target, target) { return nil }
        return named
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            == b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
