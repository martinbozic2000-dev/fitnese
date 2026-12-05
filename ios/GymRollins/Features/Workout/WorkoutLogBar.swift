import GymCore
import SwiftUI

/// The exercise screen's bottom bar during a workout, shown once every set of the exercise is done: Next exercise, or
/// Finish after the last one. While sets remain the screen has no bottom bar (owner, 2026-12-05: a clean screen like
/// Motra's): a set is logged with ✓ on its row, the rest shows at the top (`RestBar`), and "Potrdi vse serije" is in
/// the exercise's ··· menu.
struct WorkoutLogBar: View {
    let session: WorkoutSession
    let entryId: UUID
    let sets: [WorkoutSet]
    let finish: () -> Void
    /// Replaces this screen with another exercise's (the next one to do).
    let open: (UUID) -> Void

    var body: some View {
        if !sets.isEmpty, sets.allSatisfy(\.done) {
            let nextId = session.workout.nextEntryToDo(after: entryId)
            PrimaryGlassButton(title: nextId == nil ? "Končaj" : "Naslednja vaja",
                               identifier: nextId == nil ? "workout.finish" : "logging.next") {
                if let nextId { open(nextId) } else { finish() }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}
