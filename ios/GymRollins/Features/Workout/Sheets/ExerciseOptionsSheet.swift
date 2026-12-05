import GymCore
import SwiftUI

/// Per-exercise overflow menu: notes, replace the exercise, the plate calculator, the order of the exercises, add a
/// warm-up set, remove from workout, cancel. The first three open their own sheet once this one has closed
/// (`choose`); the exercise screen keeps only Add Set and history beside the sets.
struct ExerciseOptionsSheet: View {
    enum Choice { case swap, plates, reorder }

    @Bindable var session: WorkoutSession
    let entryId: UUID
    /// What was picked that opens another sheet; the caller opens it when this sheet is gone.
    var choose: (Choice) -> Void = { _ in }
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""

    private var entry: WorkoutEntry? { session.workout.entries.first { $0.id == entryId } }

    var body: some View {
        VStack(spacing: 16) {
            Capsule().fill(Color.white.opacity(0.3)).frame(width: 40, height: 5)
            if let entry {
                Text(DisplayName.of(env.library.exercise(entry.exerciseId)?.name ?? entry.exerciseId).uppercased())
                    .font(.caption.weight(.bold))
                    .kerning(0.6)
                    .foregroundStyle(Theme.textTertiary)
            }
            TextField("Notes", text: $note, axis: .vertical)
                .padding(12)
                .background(Theme.card, in: .rect(cornerRadius: 14))
                .accessibilityIdentifier("options.note")
                .onSubmit(saveNote)

            if entry?.sets.contains(where: { !$0.done }) == true {
                option("Potrdi vse serije", icon: "checkmark.circle", identifier: "options.logAll") {
                    session.logAllSets(entryId: entryId)
                }
            }
            option("Zamenjaj vajo", icon: "arrow.left.arrow.right", identifier: "options.swap") { choose(.swap) }
            option("Kalkulator plošč", icon: "square.grid.3x3", identifier: "options.plates") { choose(.plates) }
            if session.workout.entries.count > 1 {
                option("Vrstni red vaj", icon: "arrow.up.arrow.down", identifier: "options.reorder") { choose(.reorder) }
            }

            Button {
                session.addWarmup(entryId: entryId, barKg: env.profile.barKg)
                dismiss()
            } label: {
                Label("Add warm-up set", systemImage: "plus.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(12)
            .background(Theme.card, in: .rect(cornerRadius: 14))
            .disabled(!session.workout.canAddSet(entryId: entryId))
            .accessibilityIdentifier("options.addWarmup")

            Button(role: .destructive) {
                session.removeEntry(entryId)
                dismiss()
            } label: {
                Label("Remove from workout", systemImage: "trash")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Theme.destructive)
            .padding(12)
            .background(Theme.card, in: .rect(cornerRadius: 14))
            .accessibilityIdentifier("options.remove")

            GlassPillButton(title: "Cancel") { saveNote(); dismiss() }
                .frame(maxWidth: .infinity)
        }
        .padding(20)
        .presentationDetents([.large])
        .onAppear { note = entry?.note ?? "" }
        .onDisappear(perform: saveNote)
    }

    private func option(_ title: String, icon: String, identifier: String,
                        action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(12)
        .background(Theme.card, in: .rect(cornerRadius: 14))
        .accessibilityIdentifier(identifier)
    }

    private func saveNote() {
        session.setNote(entryId: entryId, note: note)
    }
}
