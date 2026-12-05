import SwiftUI

/// An exercise to show on its own page, for `sheet(item:)`.
struct ExerciseDetailLink: Identifiable, Hashable {
    let id: String
}

extension View {
    /// Opens an exercise's page (muscles first) in a sheet: lists that show an exercise but have no navigation of
    /// their own (a routine, a finished workout) open it this way, so a tap on any exercise shows its muscles.
    func exerciseDetailSheet(_ link: Binding<ExerciseDetailLink?>) -> some View {
        sheet(item: link) { item in
            NavigationStack {
                ExerciseDetailView(exerciseId: item.id)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Zapri") { link.wrappedValue = nil }
                                .accessibilityIdentifier("exerciseDetail.close")
                        }
                    }
            }
        }
    }
}
