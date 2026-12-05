import GymCore
import SwiftUI

/// Replace the current exercise. With no filter chosen the rows are the suggestions (same target, then the same body
/// part, by how often they've been logged and the owner's preferences: `ExerciseSuggestions.swap`). A muscle or gear
/// chip (the Library's, `ExerciseFilterBars`) searches the whole library instead, most-logged first. Each row says what
/// the owner lifted on it last time. `onPick` applies the choice (the running workout's entry, or today's plan).
///
/// What the rows show from the history (how often each exercise was logged, its last top set) is read once when the
/// sheet opens, not on every redraw: reading it per row made the sheet stutter.
struct SwapSheet: View {
    let exerciseId: String
    /// Not offered (e.g. the other exercises of today's plan).
    var excluded: Set<String> = []
    let onPick: (Exercise) -> Void
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var muscle: MuscleGroup?
    @State private var gear: ExerciseGear?
    @State private var history = SwapHistory()

    private var currentExercise: Exercise? { env.library.exercise(exerciseId) }
    private var isFiltering: Bool { muscle != nil || gear != nil }

    var body: some View {
        let searched = env.library.search(query: query)
        let rows = candidates(searched)
        NavigationStack {
            List {
                if let currentExercise {
                    Section {
                        ExerciseRow(exercise: currentExercise, fallbackName: currentExercise.name,
                                   subtitle: DisplayName.of(currentExercise.equipment))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
                Section {
                    ExerciseFilterBars(searched: searched, muscle: $muscle, gear: $gear, identifierPrefix: "swap")
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }
                Section {
                    if rows.isEmpty {
                        Text("Ni vaj za ta izbor.").font(.subheadline).foregroundStyle(Theme.textSecondary)
                            .listRowBackground(Color.clear)
                    }
                    ForEach(rows) { candidate in
                        Button {
                            onPick(candidate)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                ExerciseThumbnail(exercise: candidate, size: 40)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(DisplayName.of(candidate.name)).foregroundStyle(Theme.textPrimary)
                                    Text("\(DisplayName.of(candidate.equipment)) \u{00B7} "
                                         + (history.lastTime[candidate.id] ?? "Še nikoli"))
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                            }
                        }
                        .listRowBackground(Theme.card)
                        .accessibilityIdentifier("swap.row.\(candidate.id)")
                    }
                } header: {
                    SectionLabel(text: isFiltering ? "Rezultati" : "Predlogi")
                }
            }
            .listRowSeparatorTint(Theme.divider)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .searchable(text: $query, prompt: "Išči vajo")
            .toolbar {
                ToolbarItem(placement: .principal) { DisplayTitle(text: "Zamenjaj vajo", size: 22) }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Prekliči") { dismiss() }.accessibilityIdentifier("swap.cancel")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { history = SwapHistory.read(env) }
    }

    private func candidates(_ searched: [Exercise]) -> [Exercise] {
        guard let currentExercise else { return [] }
        if !isFiltering {
            return ExerciseSuggestions.swap(current: currentExercise, library: env.library,
                                            loggedCounts: history.loggedCounts, preferences: env.exercisePreferences,
                                            query: query)
                .filter { !excluded.contains($0.id) }
        }
        let counts = history.loggedCounts
        let filtered = ExerciseFilter.apply(searched, muscle: muscle, gear: gear)
            .filter { $0.id != currentExercise.id && !excluded.contains($0.id) }
        // Stable: the most-logged first, the rest in the search's order.
        let ordered = filtered.enumerated()
            .sorted { a, b in
                let (ca, cb) = (counts[a.element.id, default: 0], counts[b.element.id, default: 0])
                return ca != cb ? ca > cb : a.offset < b.offset
            }
            .map(\.element)
        return ExerciseRanking.suggestions(ordered, preferences: env.exercisePreferences, id: \.id)
    }
}

/// What the swap rows show from the owner's history, read in one pass over the recent workouts.
struct SwapHistory {
    /// How many of the recent workouts each exercise is in.
    var loggedCounts: [String: Int] = [:]
    /// "Zadnjič 25 kg × 12": the heaviest done working set of the latest workout with the exercise.
    var lastTime: [String: String] = [:]

    @MainActor
    static func read(_ env: AppEnvironment) -> SwapHistory {
        let recent = (try? env.workouts.recent(limit: 200)) ?? []
        let unit = env.profile.unit
        var result = SwapHistory()
        for workout in recent { // newest first
            for entry in workout.entries {
                result.loggedCounts[entry.exerciseId, default: 0] += 1
                guard result.lastTime[entry.exerciseId] == nil,
                      let top = entry.sets.filter({ $0.done && $0.kind == .working && $0.reps > 0 })
                        .max(by: { $0.weightKg < $1.weightKg }) else { continue }
                let load = WeightFormatter.format(kg: top.weightKg, lb: top.weightLb, unit: unit,
                                                  includeSecondary: false)
                result.lastTime[entry.exerciseId] = "Zadnjič \(load) \u{00D7} \(top.reps)"
            }
        }
        return result
    }
}
