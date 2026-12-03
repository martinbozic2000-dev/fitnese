import GymCore
import SwiftUI

struct LibraryView: View {
    /// Presenting `CustomExerciseView` and its prefilled name as one state value (rather than two separate
    /// `@State` flags) makes the sheet's initial name atomic with presentation — no risk of the sheet's content
    /// closure ever building before the name is set.
    private struct CreateRequest: Identifiable { let id = UUID(); let name: String }

    @Environment(AppEnvironment.self) private var env
    @State private var query = ""
    /// The Library's filters (owner, 2026-12-03): the muscle an exercise targets, then what it's done with.
    @State private var muscle: MuscleGroup?
    @State private var gear: ExerciseGear?
    @State private var createRequest: CreateRequest?
    @State private var showSettings = false
    /// The header shows the search field in place of its pill (owner, 2026-11-19: search behind a button in the
    /// header, as in a contacts app).
    @State private var searching = false

    var body: some View {
        // Searched once per body pass: the empty state, the header's count and the rows all read it.
        let searched = env.library.search(query: query)
        let results = ExerciseFilter.apply(searched, muscle: muscle, gear: gear)
        NavigationStack {
            ScrollView {
                // Lazy stack: the library has 1000+ entries, so rows must only be realized near
                // the visible viewport. UI tests that need a deep row search/filter it into view
                // (or scroll for it) instead of relying on it being eagerly present off-screen.
                LazyVStack(alignment: .leading, spacing: 8) {
                    filterBars(searched)
                    if results.isEmpty && !query.isEmpty { emptyState }
                    if results.isEmpty && query.isEmpty {
                        Text("Ni vaj za ta izbor.").font(.subheadline).foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 16)
                            .accessibilityIdentifier("library.filter.empty")
                    }
                    ForEach(results) { ex in
                        NavigationLink(value: ex.id) {
                            ExerciseRow(exercise: ex, fallbackName: ex.name,
                                        subtitle: "\(DisplayName.of(ex.bodyPart)) \u{00B7} \(DisplayName.of(ex.equipment))",
                                        badge: ex.isCustom ? Badge(text: "Custom", kind: .neutral) : nil)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("library.row.\(ex.id)")
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 100)
            }
            .scrollDismissesKeyboard(.immediately)
            .fixedHeader { header(count: results.count) }
            .background(Theme.background)
            .navigationDestination(for: String.self) { id in ExerciseDetailView(exerciseId: id) }
            .navigationDestination(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $createRequest) { request in CustomExerciseView(prefillName: request.name) }
        }
    }

    /// Settings, then the pill with the count of exercises shown (it follows the filters and the search),
    /// then Search and New exercise. Searching, the field takes the pill's place and ✕ closes it.
    private func header(count: Int) -> some View {
        HStack(spacing: 8) {
            SettingsCircle(identifier: "library.settings") { showSettings = true }
            if searching {
                SearchField(prompt: "Search exercises", text: $query, identifier: "library.search", focusOnAppear: true)
                HeaderButtons {
                    Button { closeSearch() } label: { HeaderIcon(systemName: "xmark") }
                        .accessibilityLabel("Close search")
                        .accessibilityIdentifier("library.closeSearch")
                }
            } else {
                HeaderPill(title: "Vaje",
                           subtitle: WorkoutText.count(count, "vaja", "vaji", "vaje", "vaj"), prefix: "library")
                HeaderButtons {
                    Button { withAnimation(.snappy) { searching = true } } label: {
                        HeaderIcon(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Search exercises")
                    .accessibilityIdentifier("library.searchButton")
                    Button { createRequest = CreateRequest(name: "") } label: { HeaderIcon(systemName: "plus") }
                        .accessibilityLabel("New exercise")
                        .accessibilityIdentifier("library.add")
                }
            }
        }
    }

    /// Back to the whole library (under the filters).
    private func closeSearch() {
        withAnimation(.snappy) {
            query = ""
            searching = false
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text("No exercises match '\(query)'")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("library.empty.title")
            SecondaryGlassButton(title: "Create '\(query)' as a Custom Exercise", identifier: "library.empty.create") {
                createRequest = CreateRequest(name: query)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    /// Two rows of chips: the muscle (its target, not secondary muscles) and the gear. Each row only offers what the
    /// search and the other row leave something for, so biceps then lists just the gear there are biceps exercises
    /// for. Tapping a chosen chip again clears it.
    private func filterBars(_ searched: [Exercise]) -> some View {
        let muscleCounts = ExerciseFilter.counts(ExerciseFilter.apply(searched, muscle: nil, gear: gear)).muscles
        let gearCounts = ExerciseFilter.counts(ExerciseFilter.apply(searched, muscle: muscle, gear: nil)).gear
        return VStack(alignment: .leading, spacing: 6) {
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
        .accessibilityIdentifier("library.filter.\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
