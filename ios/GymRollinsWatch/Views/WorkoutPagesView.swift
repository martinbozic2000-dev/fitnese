import GymWatchLink
import SwiftUI

/// The running workout, three pages side by side (swipe): controls on the left, the sets in the middle (where it opens),
/// time, calories, heart rate and the total lifted on the right.
struct WorkoutPagesView: View {
    let workout: WatchWorkout
    @State private var page = Page.sets

    enum Page: Hashable { case controls, sets, metrics }

    var body: some View {
        TabView(selection: $page) {
            ControlsPageView(workout: workout).tag(Page.controls)
            SetPageView(workout: workout).tag(Page.sets)
            MetricsPageView(workout: workout).tag(Page.metrics)
        }
        .tabViewStyle(.page)
        .navigationTitle {
            WorkoutClockText(workout: workout).foregroundStyle(WatchTheme.accent)
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Dodaj serijo, Odmor (+30 s while resting), Končaj (asks first), Pavza / Nadaljuj.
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
                control("Odmor +30 s", icon: "timer", tint: .orange) { app.workout.addRest() }
                    .disabled(app.workout.runningRest == nil)
            }
            GridRow {
                control("Končaj", icon: "stop.fill", tint: .red) { confirmingFinish = true }
                control(isPaused ? "Nadaljuj" : "Pavza", icon: isPaused ? "play.fill" : "pause.fill", tint: .yellow) {
                    app.workout.togglePause()
                }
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
                Text(app.recorder.heartRate.map { "\(Int($0.rounded()))" } ?? "--")
                    .font(.system(.title2, design: .rounded).monospacedDigit().weight(.semibold))
                Image(systemName: "heart.fill").foregroundStyle(.red)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(app.recorder.heartRate.map { "Utrip \(Int($0.rounded()))" } ?? "Utrip ni znan")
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
