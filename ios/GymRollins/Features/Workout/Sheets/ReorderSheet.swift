import GymCore
import SwiftUI

/// The order of the running workout's exercises: drag one by its handle and the whole exercise, with every set, moves
/// (to do it earlier or later than planned). Done exercises can move too.
struct ReorderSheet: View {
    let session: WorkoutSession
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(session.workout.entries) { entry in row(entry) }
                        .onMove { from, to in move(from, to) }
                } footer: {
                    Text("Primi vajo za ≡ in jo povleci gor ali dol. Premakne se cela vaja z vsemi serijami.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .toolbar {
                ToolbarItem(placement: .principal) { DisplayTitle(text: "Vrstni red", size: 22) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Končano") { dismiss() }.accessibilityIdentifier("reorder.done")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func row(_ entry: WorkoutEntry) -> some View {
        let exercise = env.library.exercise(entry.exerciseId)
        let done = entry.sets.filter(\.done).count
        return HStack(spacing: 12) {
            ExerciseThumbnail(exercise: exercise, size: 36, showsMuscles: false)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(DisplayName.of(exercise?.name ?? entry.exerciseId))
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                Text(done == 0 ? WorkoutText.count(entry.sets.count, "serija", "seriji", "serije", "serij")
                     : "\(done)/\(entry.sets.count) opravljenih")
                    .font(.caption)
                    .foregroundStyle(done == 0 ? Theme.textSecondary : Theme.success)
            }
        }
        .listRowBackground(Theme.card)
        .accessibilityIdentifier("reorder.row.\(entry.exerciseId)")
    }

    /// `List.onMove` gives the destination as an index in the list before the move: past the moved row it counts it.
    private func move(_ from: IndexSet, _ to: Int) {
        guard let source = from.first, session.workout.entries.indices.contains(source) else { return }
        let entryId = session.workout.entries[source].id
        session.moveEntry(entryId, to: to > source ? to - 1 : to)
    }
}
