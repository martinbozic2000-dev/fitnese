import GymWatchLink
import SwiftUI

/// The running workout, three pages side by side (swipe): controls on the left, the sets in the middle (where it opens),
/// time, calories, heart rate and the total lifted on the right.
struct WorkoutPagesView: View {
    @Environment(WatchAppModel.self) private var app
    let workout: WatchWorkout
    @State private var page = Page.sets
    /// The set whose window is open: by a tap on its card, or by itself for counted reps to be confirmed. Presented
    /// from here, above the pages, so it opens whichever page is shown.
    @State private var editing: SetPageView.EditedSet?

    enum Page: Hashable { case controls, sets, metrics }

    var body: some View {
        TabView(selection: $page) {
            ControlsPageView(workout: workout).tag(Page.controls)
            SetPageView(workout: workout, editing: $editing).tag(Page.sets)
            MetricsPageView(workout: workout).tag(Page.metrics)
        }
        .tabViewStyle(.page)
        .navigationTitle {
            WorkoutClockText(workout: workout).foregroundStyle(WatchTheme.accent)
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing, onDismiss: { app.workout.closeConfirmation() }) { set in
            SetEditorSheet(setId: set.id)
        }
        // The watch counted a set's reps and they have stopped: its window opens to be confirmed.
        .onChange(of: app.workout.confirmingSetId, initial: true) { _, setId in
            // An exercise changed in the open window: it stays open and follows by itself (`SetEditorSheet`).
            if let setId, editing != nil, setId == app.workout.movedToSetId { return }
            if let setId, editing?.id != setId { editing = SetPageView.EditedSet(id: setId) }
        }
    }
}

/// Dodaj serijo, Pavza / Nadaljuj, Končaj (asks first). No rest buttons (owner, 2026-12-05): a rest runs until the
/// next set is logged.
struct ControlsPageView: View {
    @Environment(WatchAppModel.self) private var app
    let workout: WatchWorkout
    @State private var confirmingFinish = false

    var body: some View {
        let isPaused = workout.pausedAt != nil
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                control("Dodaj serijo", icon: "plus", tint: WatchTheme.accent) { app.workout.addSet() }
                    .disabled(app.workout.shownEntryId == nil)
                control(isPaused ? "Nadaljuj" : "Pavza", icon: isPaused ? "play.fill" : "pause.fill", tint: .yellow) {
                    app.workout.togglePause()
                }
            }
            GridRow {
                control("Končaj", icon: "stop.fill", tint: .red) { confirmingFinish = true }
                    .gridCellColumns(2)
            }
        }
        .alert("Končaj trening?", isPresented: $confirmingFinish) {
            Button("Končaj", role: .destructive) { app.workout.finish() }
            Button("Prekliči", role: .cancel) {}
        } message: {
            Text("Opravljene serije se shranijo, neopravljene ne.")
        }
    }

    private func control(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Capsule().fill(tint.opacity(0.25)))
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Time, active calories, heart rate and the total lifted.
struct MetricsPageView: View {
    @Environment(WatchAppModel.self) private var app
    let workout: WatchWorkout

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WorkoutClockText(workout: workout)
                .font(.system(.title, design: .rounded).monospacedDigit().weight(.semibold))
            metric(app.recorder.activeCalories.map { "\(Int($0.rounded()))" } ?? "–", label: "kcal")
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    Text(app.recorder.heartRate.map { "\(Int($0.rounded()))" } ?? "--")
                        .font(.system(.title2, design: .rounded).monospacedDigit().weight(.semibold))
                    Image(systemName: "heart.fill").foregroundStyle(.red)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(app.recorder.heartRate.map { "Utrip \(Int($0.rounded()))" } ?? "Utrip ni znan")
                Spacer(minLength: 0)
                if app.recorder.status.isRunning { MotionMark() }
            }
            if let total = workout.liftedTotal {
                metric(WatchFormat.weight(total.rounded()), label: "\(workout.unit?.rawValue ?? "kg") skupaj")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func metric(_ value: String, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value).font(.system(.title2, design: .rounded).monospacedDigit().weight(.semibold))
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A small wave beside the heart rate while the session runs: green while the wrist's motion is being written (for
/// automatic rep counting), grey for the first seconds, orange when nothing is being written. Looked at again every
/// few seconds, so a recording that stops shows.
struct MotionMark: View {
    @Environment(WatchAppModel.self) private var app

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let health = app.motion.health(at: context.date)
            Image(systemName: "waveform.path")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Self.color(health))
                .accessibilityLabel(Self.label(health))
        }
    }

    static func color(_ health: MotionRecordingHealth) -> Color {
        switch health {
        case .recording: WatchTheme.success
        case .starting: .secondary
        case .off, .stalled: .orange
        }
    }

    static func label(_ health: MotionRecordingHealth) -> String {
        switch health {
        case .recording: "Gibanje se snema"
        case .starting: "Snemanje gibanja se začenja"
        case .off, .stalled: "Gibanje se ne snema"
        }
    }
}

/// The workout's active time (pauses excluded), ticking on its own.
struct WorkoutClockText: View {
    let workout: WatchWorkout

    var body: some View {
        if let pausedAt = workout.pausedAt {
            Text(WatchFormat.clock(pausedAt.timeIntervalSince(workout.startedAt) - workout.pausedSeconds))
                .foregroundStyle(.yellow)
                .accessibilityLabel("Trening je na pavzi")
        } else {
            let start = workout.startedAt.addingTimeInterval(workout.pausedSeconds)
            Text(timerInterval: start...Date.distantFuture, countsDown: false)
        }
    }
}
