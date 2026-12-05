import GymCore
import SwiftUI

/// Two rows of chips: the muscle an exercise targets (not its secondary muscles) and what it's done with. Each row only
/// offers what `searched` and the other row leave something for, so biceps then lists just the gear there are biceps
/// exercises for. Tapping a chosen chip again clears it. Used by the Library and by Replace Exercise.
struct ExerciseFilterBars: View {
    let searched: [Exercise]
    @Binding var muscle: MuscleGroup?
    @Binding var gear: ExerciseGear?
    /// Accessibility identifiers: "<prefix>.filter.<chip>".
    var identifierPrefix = "library"

    var body: some View {
        let muscleCounts = ExerciseFilter.counts(ExerciseFilter.apply(searched, muscle: nil, gear: gear)).muscles
        let gearCounts = ExerciseFilter.counts(ExerciseFilter.apply(searched, muscle: muscle, gear: nil)).gear
        VStack(alignment: .leading, spacing: 6) {
            chipRow(label: "Mišica") {
                chip(title: "Vse", id: "all", selected: muscle == nil) { muscle = nil }
                ForEach(MuscleGroup.allCases.filter { muscleCounts[$0, default: 0] > 0 || $0 == muscle }) { group in
                    chip(title: MuscleNameSl.of(group), id: group.rawValue, selected: muscle == group) {
                        muscle = muscle == group ? nil : group
                    }
                }
            }
            chipRow(label: "Oprema") {
                chip(title: "Vse", id: "gear.all", selected: gear == nil) { gear = nil }
                ForEach(ExerciseGear.allCases.filter { gearCounts[$0, default: 0] > 0 || $0 == gear }) { kind in
                    chip(title: kind.nameSl, id: "gear.\(kind.rawValue)", selected: gear == kind) {
                        gear = gear == kind ? nil : kind
                    }
                }
            }
        }
    }

    private func chipRow<Chips: View>(label: String, @ViewBuilder chips: () -> Chips) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) { chips() }
                }
            }
        }
    }

    private func chip(title: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(selected ? .bold : .semibold))
                .foregroundStyle(selected ? Theme.background : Theme.textPrimary)
        }
        .buttonStyle(HitAreaButtonStyle())
        .glassCapsule(tint: selected ? Theme.textPrimary : nil)
        .accessibilityIdentifier("\(identifierPrefix).filter.\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
