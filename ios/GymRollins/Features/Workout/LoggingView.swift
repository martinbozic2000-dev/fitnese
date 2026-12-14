import GymCore
import SwiftUI

/// The exercise screen: top bar (back, options, clock, Finish), a strip of the workout's exercises, the exercise card
/// (thumbnail, name, target, the set table "Serija | Odmor | Pon. | kg | ✓" with "Koliko še v rezervi?" under the set
/// just logged, Add Set with rest / plates / history / swap, and last time's numbers), the other exercises collapsed,
/// and a floating bottom bar. The same screen serves a running workout (Log All Sets + Log Set, replaced by the rest
/// bar while resting) and the day's plan on Today before it starts ("plan mode": one Start Workout button on today, no
/// clock or ✓, `···` is Today's exercise menu). What it shows and edits goes through `ExerciseScreenModel`.
struct LoggingView: View {
    let model: ExerciseScreenModel
    /// Workout mode: finishes the workout (last exercise done).
    var finish: () -> Void = {}
    /// Workout mode: swaps this screen for another exercise's (Next exercise).
    var openEntry: (UUID) -> Void = { _ in }
    /// Plan mode: starts the day's workout (today only, `canStart`) and opens it on this item.
    var startWorkout: (UUID) -> Void = { _ in }
    /// Plan mode: false on a later day (it can be edited, not started).
    var canStart = true
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var showOptions = false
    /// "Ura ne snema": how to get the watch recording (Apple Fitness, Strava).
    @State private var showWatchHelp = false
    @State private var showRestSettings = false
    @State private var showHistory = false
    @State private var showPlates = false
    @State private var showSwap = false
    /// Another exercise of the workout picked for Zamenjaj vajo from its long press.
    @State private var swapOther: OtherSwap?
    @State private var showReorder = false
    /// What the ··· menu picked that opens its own sheet, opened once the menu has closed.
    @State private var optionsChoice: ExerciseOptionsSheet.Choice?
    @State private var detailExercise: String?
    /// The thumbnail's how-to: the same exercise page, opened on its instructions.
    @State private var howToExercise: String?
    @State private var confirmingNever: String?
    @State private var menuError: String?
    @State private var history: [SessionResult] = []
    /// The one focus state for every box on the screen (see `SetTimelineRow`).
    @FocusState private var focus: SetField?
    /// The box being typed in, from its first keystroke until it is left (`SetEdit`): its text, which it shows as
    /// typed, and the snapshot of the sets the edit started from. One box is edited at a time; every other box shows
    /// its set's value. Every keystroke is written as it goes; the edit ends when focus leaves the box, on "Done",
    /// before logging, starting or a structural edit, and when the screen goes away.
    @State private var edit: SetEdit?
    /// "Vse serije" (true) or "Samo ta serija" for a typed weight: kept while the screen is open.
    @State private var weightCarries = true
    /// Bumped when the list starts scrolling or focus moves: closes an open swipe-to-delete button.
    @State private var swipeCloser = 0
    /// The logged set whose ✓ was tapped: "Serija ni bila opravljena?" is open for it.
    @State private var reopening: WorkoutSet?

    private var exercise: Exercise? { model.exerciseId.flatMap { env.library.exercise($0) } }

    var body: some View {
        Group {
            if let sets = model.sets, let exerciseId = model.exerciseId {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            topBar
                            progressStrip
                            restRow
                            if let menuError {
                                Text(menuError).font(.footnote).foregroundStyle(Theme.destructive)
                            }
                            exerciseCard(exerciseId, sets: sets)
                            otherExercises
                        }
                        .padding(.top, 4)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 120)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onScrollPhaseChange { _, phase in
                        if phase == .interacting { swipeCloser += 1 }
                    }
                    .onChange(of: focus) { old, new in
                        swipeCloser += 1
                        if let old { commit(old) }
                        if let new { withAnimation { proxy.scrollTo(new.setId, anchor: .center) } }
                    }
                }
                // Under the keyboard too: otherwise the window's black shows behind the bar above the keys.
                .background { Theme.background.ignoresSafeArea() }
                // While a box is being edited the log bar gives way to the keyboard bar: it rides up with
                // the keyboard and would otherwise sit on top of the lower rows, so a tap meant for a box
                // would hit the bar's button instead.
                .safeAreaInset(edge: .bottom) {
                    if focus == nil {
                        bottomBar(sets)
                    } else {
                        KeyboardBar(canMovePrevious: canMoveFocus(-1, sets: sets),
                                    canMoveNext: canMoveFocus(1, sets: sets),
                                    movePrevious: { moveFocus(-1, sets: sets) },
                                    moveNext: { moveFocus(1, sets: sets) },
                                    done: { focus = nil },
                                    carries: weightScope(sets))
                    }
                }
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .sheet(isPresented: $showRestSettings) {
            RestSettingsSheet(model: model, exercise: exercise,
                              usual: model.exerciseId.flatMap { env.usualRest(exerciseId: $0) })
        }
        .sheet(isPresented: $showHistory) {
            // `ExerciseHistoryView` doesn't wrap its own `NavigationStack` (nesting one inside
            // Body's existing stack broke that push entry point), so the sheet provides it here.
            if let exerciseId = model.exerciseId { NavigationStack { ExerciseHistoryView(exerciseId: exerciseId) } }
        }
        .sheet(isPresented: $showPlates) {
            if let sets = model.sets {
                let targets = PlateTargets.targets(for: sets)
                PlatesSheet(targets: targets,
                            current: PlateTargets.current(in: targets, sets: sets, editing: focus?.setId)?.id,
                            sledKg: sledKg)
            }
        }
        .sheet(isPresented: $showSwap) {
            if let exerciseId = model.exerciseId {
                SwapSheet(exerciseId: exerciseId, excluded: model.swapExcluded, onPick: swap)
            }
        }
        .sheet(item: $swapOther) { other in
            SwapSheet(exerciseId: other.exerciseId) { swap(entryId: other.id, to: $0) }
        }
        .sheet(isPresented: $showOptions, onDismiss: openOptionsChoice) {
            if case .workout(let session, let entryId) = model {
                ExerciseOptionsSheet(session: session, entryId: entryId) { optionsChoice = $0 }
            }
        }
        .sheet(isPresented: $showReorder) {
            if case .workout(let session, _) = model { ReorderSheet(session: session) }
        }
        .navigationDestination(item: $detailExercise) { ExerciseDetailView(exerciseId: $0) }
        .navigationDestination(item: $howToExercise) { ExerciseDetailView(exerciseId: $0, initialTab: .instructions) }
        .exercisePreferenceConfirmation($confirmingNever, error: $menuError)
        .onDisappear(perform: commitAll)
        // Typed text means the old unit: never reinterpret it (what it parsed to is already written).
        .onChange(of: env.profile.unit) { _, _ in edit = nil }
        .task(id: model.id) {
            if case .workout(let session, let entryId) = model { session.select(entryId) }
        }
        // Keyed by the exercise, not the entry: a swap keeps the entry id but changes the exercise.
        .task(id: model.exerciseId) {
            history = model.exerciseId.flatMap { try? env.workouts.history(exerciseId: $0, limit: 1) } ?? []
        }
    }

    // MARK: Top bar

    /// Back and options on the left, the clock (or "Edited") in the middle, Finish on the right.
    private var topBar: some View {
        ZStack {
            HStack(spacing: 8) {
                closeButton
                Spacer()
                optionsButton
                finishButton
            }
            heroStatus
        }
        .frame(minHeight: Theme.minTapSize)
    }

    @ViewBuilder
    private var finishButton: some View {
        if case .workout = model {
            Button {
                commitAll()
                focus = nil
                finish()
            } label: {
                Image(systemName: "flag.checkered")
            }
            .glassCircle()
            .accessibilityLabel("Končaj trening")
            .accessibilityIdentifier("logging.finish")
        }
    }

    /// One segment per exercise: done green, this one in the accent, the rest grey.
    @ViewBuilder
    private var progressStrip: some View {
        if case .workout(let session, let entryId) = model, session.workout.entries.count > 1 {
            HStack(spacing: 5) {
                ForEach(session.workout.entries) { entry in
                    Capsule()
                        .fill(stripColor(entry, current: entryId))
                        .frame(height: 4)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(progressText(session.workout.entries))
            .accessibilityIdentifier("logging.progress")
        }
    }

    private func stripColor(_ entry: WorkoutEntry, current: UUID) -> Color {
        if !entry.sets.isEmpty && entry.sets.allSatisfy(\.done) { return Theme.success }
        return entry.id == current ? Theme.accent : Theme.cardInner
    }

    private func progressText(_ entries: [WorkoutEntry]) -> String {
        let done = entries.filter { !$0.sets.isEmpty && $0.sets.allSatisfy(\.done) }.count
        return "Opravljenih \(done) od \(entries.count) vaj"
    }

    // MARK: Exercise card

    private func exerciseCard(_ exerciseId: String, sets: [WorkoutSet]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                howToButton(exerciseId)
                VStack(alignment: .leading, spacing: 3) {
                    Text(DisplayName.of(exercise?.name ?? exerciseId))
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("logging.title")
                    if let target = targetLine(sets) {
                        Text(target).font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            setsSection(sets)
            actionsRow
            progressionHint(sets)
        }
        .padding(12)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
    }

    /// "3 × 8 · 100 kg": today's working sets.
    private func targetLine(_ sets: [WorkoutSet]) -> String? {
        let working = sets.filter { $0.kind == .working }
        guard let first = working.first else { return nil }
        let mode = SetFieldFormat.mode(exercise: exercise, sets: sets)
        switch mode {
        case .reps:
            let load = WeightFormatter.format(kg: first.weightKg, lb: first.weightLb, unit: env.profile.unit,
                                              includeSecondary: false)
            return "\(working.count) \u{00D7} \(first.reps) \u{00B7} \(load)"
        case .time:
            return "\(working.count) \u{00D7} \(first.sec ?? 0) s"
        case .cardio:
            return working.count == 1 ? "1 serija" : "\(working.count) serije"
        }
    }

    /// Thumbnail of the exercise: opens its details (how to do it).
    private func howToButton(_ exerciseId: String) -> some View {
        Button { howToExercise = exerciseId } label: {
            ExerciseThumbnail(exercise: exercise, size: 44, showsMuscles: false)
                .clipShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Kako izvesti vajo")
        .accessibilityIdentifier("logging.howto")
    }

    // MARK: Actions + hint

    /// Add Set, history and replace (owner, 2026-12-06: replace has to be in sight, not only in ···). In a workout the
    /// rest is set by tapping a rest in the table, and plates and the order of the exercises are in ···. Today's plan
    /// keeps rest and plates here too.
    private var actionsRow: some View {
        HStack(spacing: 8) {
            addSetButton
            if model.isPlan {
                iconButton("timer", label: "Odmor \(DurationFormatter.clock(model.restSeconds))",
                           identifier: "logging.chip.rest") { showRestSettings = true }
                iconButton("square.grid.3x3", label: "Kalkulator plošč", identifier: "logging.chip.plates") {
                    showPlates = true
                }
            }
            iconButton("chart.bar", label: "Zgodovina", identifier: "logging.chip.history") { showHistory = true }
            iconButton("arrow.left.arrow.right", label: "Zamenjaj vajo", identifier: "logging.chip.swap") {
                commitAll()
                focus = nil
                showSwap = true
            }
        }
        .padding(.top, 2)
    }

    private func iconButton(_ icon: String, label: String, identifier: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: Theme.minTapSize, height: Theme.minTapSize)
                .background(Theme.cardInner, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var addSetButton: some View {
        Button {
            editSets { model.addSet() }
        } label: {
            Label("Dodaj serijo", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: Theme.minTapSize)
                .background(Theme.cardInner, in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(!model.canAddSet)
        .accessibilityIdentifier("logging.addSet")
    }

    @ViewBuilder
    private func progressionHint(_ sets: [WorkoutSet]) -> some View {
        if let last = history.first, let working = sets.first(where: { $0.kind == .working }) {
            let unit = env.profile.unit
            let lastCount = max(last.reps.count, 1)
            let lastReps = last.reps.first ?? 0
            let lastLoad = WeightFormatter.format(kg: last.weightKg, lb: last.weightLb, unit: unit, includeSecondary: false)
            let todayLoad = WeightFormatter.format(kg: working.weightKg, lb: working.weightLb, unit: unit,
                                                   includeSecondary: false)
            Text("Zadnjič \(lastCount) \u{00D7} \(lastReps) @ \(lastLoad). Danes \(todayLoad) \u{00D7} \(working.reps).")
                .font(.caption)
                .foregroundStyle(Theme.success)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .accessibilityIdentifier("logging.hint")
        }
    }

    // MARK: Set table

    /// What the weight is made of, under the active set's weight: a bar or a sled, plus plates.
    private var platesCaption: String? {
        guard let exercise else { return nil }
        if exercise.isBarbellLoaded { return "Drog + plošče" }
        return exercise.isSledLoaded ? "Sani + plošče" : nil
    }

    /// The empty sled the plate calculator loads, for a sled exercise.
    private var sledKg: Double? {
        guard exercise?.isSledLoaded ?? false else { return nil }
        return SledWeight.kg(env.defaults, unit: env.profile.unit)
    }

    private func setsSection(_ sets: [WorkoutSet]) -> some View {
        let unit = env.profile.unit
        let mode = SetFieldFormat.mode(exercise: exercise, sets: sets)
        let activeId = activeSet(sets)?.id
        let ordinals = SetOrdinal.ordinals(for: sets)
        let showsRest = !dynamicTypeSize.isAccessibilitySize
        let workingRest = DurationFormatter.clock(model.restSeconds)
        let warmupRest = DurationFormatter.clock(model.warmupRestSeconds(profile: env.profile))
        // The rest before each set: on a done set the rest actually taken (`ActualRest`), else the warm-up rest before
        // the first set after the warm-ups, else the exercise's ("–" for a warm-up or drop set, drawn by the row).
        let restLabel: (Int) -> String? = { offset in
            guard showsRest else { return nil }
            if let taken = ActualRest.before(sets, at: offset, mode: mode) { return DurationFormatter.clock(TimeInterval(taken)) }
            return RestBefore.of(sets, at: offset) == .afterWarmup ? warmupRest : workingRest
        }
        return VStack(alignment: .leading, spacing: 8) {
            SetTableHeader(mode: mode, unit: unit, showsRest: showsRest, showsCheck: !model.isPlan)
            ForEach(Array(sets.enumerated()), id: \.element.id) { offset, set in
                let remove: (() -> Void)? = model.canRemoveSet(set) ? { editSets { model.removeSet(set) } } : nil
                let log: (() -> Void)? = (set.id == activeId && !model.isPlan) ? { logActiveSet() } : nil
                let reopen: (() -> Void)? = model.canReopenSet(set) ? { reopening = set } : nil
                SetTimelineRow(set: set, index: offset, ordinal: ordinals[offset], isActive: set.id == activeId,
                              mode: mode, unit: unit, platesCaption: platesCaption,
                              text: { draftBinding($0, set: set) }, focus: $focus, isPlanned: model.isPlan,
                              restLabel: restLabel(offset), onRestTap: { showRestSettings = true }, onLog: log,
                              onReopen: reopen, onRemove: remove,
                              onSetKind: { kind in editSets { model.setKind(set, to: kind) } },
                              canSetKind: { model.canSetKind($0, of: set) },
                              swipeCloser: swipeCloser, effort: EffortTarget.of(set, exercise: exercise, mode: mode))
                    .id(set.id)
                if set.id == model.effortPromptSetId(mode: mode) { // optional rating of the set just logged; the rest keeps running
                    SetEffortRow(rir: set.rir) { model.rateSet(set, tapping: $0) }
                }
            }
            let marks = Set(sets.filter { !$0.done }.compactMap { EffortTarget.of($0, exercise: exercise, mode: mode) })
            if !marks.isEmpty {
                EffortLegend(targets: [EffortTarget.failure, .reserve].filter(marks.contains))
            }
        }
        .confirmationDialog("Serija ni bila opravljena?", isPresented: reopeningShown, titleVisibility: .visible,
                            presenting: reopening) { set in
            Button("Odstrani kljukico", role: .destructive) { editSets { model.reopenSet(set) } }
            Button("Prekliči", role: .cancel) {}
        } message: { _ in
            Text("Vrednosti ostanejo, serijo lahko potrdiš znova.")
        }
    }

    private func activeSet(_ sets: [WorkoutSet]) -> WorkoutSet? { sets.first { !$0.done } }

    /// ✓ on the active row: logs the next undone set of the exercise this screen shows, with its committed values.
    private func logActiveSet() {
        guard case .workout(let session, let entryId) = model else { return }
        commitAll()
        focus = nil
        guard let active = session.entry(entryId)?.sets.first(where: { !$0.done }) else { return }
        session.logNextSet(entryId: entryId, weight: active.weight, reps: active.reps, sec: active.sec)
    }

    // MARK: Other exercises

    /// The workout's other exercises, collapsed: a dash per working set (green once done). A tap opens one.
    @ViewBuilder
    private var otherExercises: some View {
        if case .workout(let session, let entryId) = model {
            let others = session.workout.entries.filter { $0.id != entryId }
            if !others.isEmpty {
                Text("Ostale vaje")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.top, 4)
                ForEach(others) { entry in otherExerciseCard(entry) }
            }
        }
    }

    private func otherExerciseCard(_ entry: WorkoutEntry) -> some View {
        let working = entry.sets.filter { $0.kind == .working }
        let allDone = !entry.sets.isEmpty && entry.sets.allSatisfy(\.done)
        let item = env.library.exercise(entry.exerciseId)
        return Button {
            commitAll()
            focus = nil
            openEntry(entry.id)
        } label: {
            HStack(spacing: 12) {
                ExerciseThumbnail(exercise: item, size: 40, showsMuscles: false)
                    .clipShape(.rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(DisplayName.of(item?.name ?? entry.exerciseId))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 5) {
                        ForEach(working) { set in
                            Capsule()
                                .fill(set.done ? Theme.success : Theme.divider)
                                .frame(width: 20, height: 5)
                        }
                        Text(otherSummary(working))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.leading, 4)
                    }
                }
                Spacer(minLength: 0)
                if allDone {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.black))
                        .foregroundStyle(Theme.success)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.card, in: .rect(cornerRadius: 16))
            .opacity(allDone ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { swapOther = OtherSwap(id: entry.id, exerciseId: entry.exerciseId) } label: {
                Label("Zamenjaj vajo", systemImage: "arrow.left.arrow.right")
            }
            Button { showReorder = true } label: { Label("Vrstni red vaj", systemImage: "arrow.up.arrow.down") }
        }
        .accessibilityIdentifier("logging.other.\(entry.exerciseId)")
    }

    private func otherSummary(_ working: [WorkoutSet]) -> String {
        guard let first = working.first else { return "" }
        let load = WeightFormatter.format(kg: first.weightKg, lb: first.weightLb, unit: env.profile.unit,
                                          includeSecondary: false)
        return "\(working.count) \u{00D7} \(first.reps) \u{00B7} \(load)"
    }
}

// MARK: - Hero controls

extension LoggingView {
    /// The running rest and the watch's heart rate, under the progress strip, while a rest runs (and on past its end
    /// until the next set): one row, always in view while training.
    @ViewBuilder
    private var restRow: some View {
        if case .workout(let session, _) = model, session.rest != nil {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let now = env.now()
                if let rest = session.runningRest(at: now) {
                    RestBar(rest: rest, now: now,
                            heartRate: env.liveHeartRate?.shown(for: session.workout.id, at: now))
                }
            }
        }
    }

    /// Opens what the ··· menu picked, now that the menu is gone.
    private func openOptionsChoice() {
        guard let choice = optionsChoice else { return }
        optionsChoice = nil
        commitAll()
        focus = nil
        switch choice {
        case .swap: showSwap = true
        case .plates: showPlates = true
        case .reorder: showReorder = true
        }
    }

    /// The workout clock; before the workout (plan mode) there is none, only "Edited" once the day's sets changed.
    @ViewBuilder
    private var heroStatus: some View {
        switch model {
        case .workout(let session, _): clockCapsule(session)
        case .plan:
            if model.isEdited {
                Label("Urejeno", systemImage: "pencil")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .glassCapsule(interactive: false)
                    .accessibilityIdentifier("logging.edited")
            }
        }
    }

    /// The workout clock, and whether the Apple Watch records the workout: green while it does, orange once it should
    /// have started and hasn't (a tap says how to fix it).
    private func clockCapsule(_ session: WorkoutSession) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let elapsed = session.elapsed(at: env.now())
            let watch = WatchRecordingStatus.of(elapsed: elapsed, healthEnabled: env.health.isEnabled,
                                                watchAppInstalled: WatchPresence.appInstalled,
                                                claimedByWatch: env.health.isClaimedByWatch(session.workout.id))
            Button { if watch == .notRecording { showWatchHelp = true } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "timer").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    Text(DurationFormatter.clock(elapsed)).font(Theme.number(15))
                    watchIcon(watch)
                }
                .foregroundStyle(Theme.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityValue(Self.watchLabel(watch) ?? "")
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .glassCapsule()
        .accessibilityIdentifier("logging.clock")
        .alert("Ura ne snema", isPresented: $showWatchHelp) {
            Button("V redu", role: .cancel) {}
        } message: {
            Text("Odpri Fitnese na uri in dovoli dostop do Zdravja. Ura nato začne snemati utrip in kalorije, "
                + "trening pa se shrani v Apple Fitness in od tam na Stravo.")
        }
    }

    @ViewBuilder
    private func watchIcon(_ status: WatchRecordingStatus) -> some View {
        switch status {
        case .notApplicable: EmptyView()
        case .waiting:
            Image(systemName: "applewatch").font(.caption).foregroundStyle(Theme.textSecondary)
        case .recording:
            Image(systemName: "applewatch.radiowaves.left.and.right").font(.caption).foregroundStyle(Theme.success)
        case .notRecording:
            Image(systemName: "applewatch.slash").font(.caption.weight(.semibold)).foregroundStyle(Theme.record)
        }
    }

    static func watchLabel(_ status: WatchRecordingStatus) -> String? {
        switch status {
        case .notApplicable, .waiting: nil
        case .recording: "Ura snema"
        case .notRecording: "Ura ne snema"
        }
    }

    @ViewBuilder
    private var optionsButton: some View {
        switch model {
        case .workout:
            Button { showOptions = true } label: { Image(systemName: "ellipsis") }
                .glassCircle()
                .accessibilityLabel("Več možnosti")
                .accessibilityIdentifier("logging.options")
        case .plan(let editor, let itemId):
            Menu {
                if let exerciseId = model.exerciseId {
                    TodayExerciseMenuItems(
                        exerciseId: exerciseId, isEdited: model.isEdited,
                        confirmingNever: $confirmingNever, error: $menuError,
                        onDetails: { detailExercise = exerciseId }, onHistory: { showHistory = true },
                        onReplace: { showSwap = true }, onReset: { resetSets(editor, itemId) },
                        onDelete: { editor.delete(itemId) })
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .glassCircle()
            .accessibilityLabel("Več možnosti")
            .accessibilityIdentifier("logging.options")
        }
    }

    /// Back arrow on the left, where iOS puts Back (the screen is pushed, not presented).
    private var closeButton: some View {
        Button { dismiss() } label: { Image(systemName: "chevron.left") }
            .glassCircle()
            .accessibilityLabel("Nazaj")
            .accessibilityIdentifier("logging.close")
    }
}

// MARK: - Bottom bar, sheets and typing

extension LoggingView {
    // MARK: Bottom bar

    @ViewBuilder
    private func bottomBar(_ sets: [WorkoutSet]) -> some View {
        switch model {
        case .workout(let session, let entryId):
            WorkoutLogBar(session: session, entryId: entryId, sets: sets, finish: finish, open: openEntry)
        case .plan where canStart:
            PrimaryGlassButton(title: "Začni trening", identifier: "logging.startWorkout") {
                commitAll()
                startWorkout(model.id)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        case .plan:
            EmptyView()
        }
    }

    /// The edit in progress was on the old exercise's sets: it ends (its typing is already written).
    private func swap(to candidate: Exercise) {
        edit = nil
        let history = (try? env.workouts.history(exerciseId: candidate.id, limit: 5)) ?? []
        model.swap(to: candidate, profile: env.profile, history: history, loads: env.gymLoads(candidate.id))
    }

    /// Replaces another exercise of the workout (its long press), in place: this screen stays on its own exercise.
    private func swap(entryId: UUID, to candidate: Exercise) {
        guard case .workout(let session, _) = model else { return }
        let history = (try? env.workouts.history(exerciseId: candidate.id, limit: 5)) ?? []
        ExerciseScreenModel.workout(session, entryId: entryId)
            .swap(to: candidate, profile: env.profile, history: history, loads: env.gymLoads(candidate.id))
    }

    struct OtherSwap: Identifiable {
        let id: UUID
        let exerciseId: String
    }

    private func resetSets(_ editor: TodayPlanEditor, _ itemId: UUID) {
        (edit, focus) = (nil, nil)
        editor.resetSets(itemId)
    }

    // MARK: Typing

    /// Runs a structural edit (add / remove / warm-up) once the edit in progress has ended.
    private func editSets(_ change: () -> Void) { commitAll(); change() }

    /// Whether the question about a logged set's ✓ is open; closing it forgets the set.
    private var reopeningShown: Binding<Bool> {
        Binding(get: { reopening != nil }, set: { if !$0 { reopening = nil } })
    }

    /// A box's text: the edit's while it is typed in, else its set's value. Every keystroke is written at once, in one
    /// save (`ExerciseScreenModel.type`): later sets follow live, text that doesn't parse (a cleared box) puts them back
    /// as they were, and in plan mode a workout started meanwhile (from the watch) gets the latest number.
    private func draftBinding(_ field: SetField, set: WorkoutSet) -> Binding<String> {
        Binding(get: {
                    if let edit, edit.field == field { return edit.text }
                    return SetFieldFormat.display(field, set: set, unit: env.profile.unit)
                },
                set: {
                    edit = model.type($0, in: field, continuing: edit, unit: env.profile.unit,
                                      carries: Self.isWeight(field) ? weightCarries : true)
                })
    }

    private static func isWeight(_ field: SetField) -> Bool {
        if case .weight = field { return true }
        return false
    }

    /// The "Vse serije / Samo ta serija" choice while a weight box is focused and later sets would take its value;
    /// switching it mid-edit writes or takes back the later sets' weight at once.
    private func weightScope(_ sets: [WorkoutSet]) -> Binding<Bool>? {
        guard let field = focus, Self.isWeight(field) else { return nil }
        let current = edit?.field == field ? edit : SetEdit(field: field, sets: sets, unit: env.profile.unit)
        guard current?.hasFollowers == true else { return nil }
        return Binding(get: { weightCarries }, set: { carries in
            weightCarries = carries
            if let edit, edit.field == field { self.edit = model.rescope(edit, carries: carries) }
        })
    }

    /// Every box on the screen in order: each set top to bottom, within a set the mode's field order.
    private func orderedFields(_ sets: [WorkoutSet]) -> [SetField] {
        let mode = SetFieldFormat.mode(exercise: exercise, sets: sets)
        return sets.flatMap { SetFieldFormat.fields(for: mode, setId: $0.id) }
    }

    private func canMoveFocus(_ step: Int, sets: [WorkoutSet]) -> Bool {
        let fields = orderedFields(sets)
        guard let current = focus, let index = fields.firstIndex(of: current) else { return false }
        return fields.indices.contains(index + step)
    }

    /// Previous / next box; the old box is committed by the focus change.
    private func moveFocus(_ step: Int, sets: [WorkoutSet]) {
        guard canMoveFocus(step, sets: sets), let current = focus,
              let index = orderedFields(sets).firstIndex(of: current) else { return }
        focus = orderedFields(sets)[index + step]
    }

    /// Ends the box's edit. Its last text is already written (or, when it didn't parse, the sets are back as they
    /// were), so the box shows its set's value again.
    private func commit(_ field: SetField) {
        if edit?.field == field { edit = nil }
    }

    /// Ends whichever edit is in progress.
    private func commitAll() { edit = nil }
}
