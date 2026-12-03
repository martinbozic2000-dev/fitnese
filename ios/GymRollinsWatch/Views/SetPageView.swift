import GymWatchLink
import SwiftUI

/// The middle page of a running workout: the rest on top while resting, then the shown exercise's sets — done ones with
/// a ✓, the next one as a card (exercise name, kg × reps on the Digital Crown, ✓ logs it), the rest dimmed — and the
/// previous / next exercise.
struct SetPageView: View {
    @Environment(WatchAppModel.self) private var app
    let workout: WatchWorkout

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let rest = app.workout.runningRest { RestBanner(rest: rest) }
                if !app.recorder.status.isRunning && !app.recorder.isBusy { NotRecordingBanner() }
                header
                if let rows = workout.sets, !rows.isEmpty {
                    ForEach(rows) { row in
                        if row.id == workout.next?.setId, let next = workout.next {
                            CurrentSetCard(next: next, label: row.label)
                        } else {
                            SetRowView(row: row)
                        }
                    }
                } else if let next = workout.next {
                    CurrentSetCard(next: next, label: nil)
                }
                if workout.next == nil {
                    Text(workout.status).font(.footnote).foregroundStyle(.secondary)
                }
                exerciseButtons
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let number = workout.exerciseNumber, let count = workout.exerciseCount {
                Text("Vaja \(number)/\(count)").font(.caption2).foregroundStyle(.secondary)
            }
            Text(workout.exerciseName ?? workout.next?.exerciseName ?? workout.name)
                .font(.headline)
                .lineLimit(2)
        }
    }

    private var exerciseButtons: some View {
        HStack {
            Button { app.workout.show(.previous) } label: { Image(systemName: "chevron.backward") }
                .disabled(!app.workout.canShow(.previous))
                .accessibilityLabel("Prejšnja vaja")
            Button { app.workout.show(.next) } label: { Image(systemName: "chevron.forward") }
                .disabled(!app.workout.canShow(.next))
                .accessibilityLabel("Naslednja vaja")
        }
        .padding(.top, 4)
    }
}

/// A set that isn't next: its number (or WU / D / CD), "8 × 100 kg", and a ✓ once done.
struct SetRowView: View {
    let row: WatchSetRow

    var body: some View {
        HStack(spacing: 8) {
            Text(row.label)
                .font(.system(.body, design: .rounded).weight(.bold))
                .foregroundStyle(Int(row.label) == nil ? WatchTheme.warmup : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 28)
            Text(row.detail)
                .font(.system(.body, design: .rounded).monospacedDigit())
                .foregroundStyle(row.done ? .primary : .secondary)
            Spacer(minLength: 0)
            if row.done {
                Image(systemName: "checkmark").font(.footnote.weight(.black)).foregroundStyle(WatchTheme.success)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .opacity(row.done ? 1 : 0.7)
        .accessibilityElement(children: .combine)
    }
}

/// The set to log: "» Serija 2", kg and reps with − / + (or tap one and turn the Digital Crown) and ✓.
struct CurrentSetCard: View {
    @Environment(WatchAppModel.self) private var app
    let next: WatchNextSet
    let label: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: "chevron.forward.2")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WatchTheme.accent)
            if next.canLog {
                SetEditor(next: next)
            } else {
                Text(next.setDetail).font(.title3.weight(.semibold))
                Text("To serijo zapiši na iPhonu.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(WatchTheme.accent.opacity(0.18)))
    }

    private var title: String {
        guard let label else { return next.setLabel }
        switch label {
        case "WU", "W": return "Ogrevanje"
        case "D": return "Drop set"
        case "CD": return "Ohlajanje"
        default: return "Serija \(label)"
        }
    }
}

/// Weight and reps, each with − and + beside it (owner, 2026-12-03) and on the Digital Crown (tap a value to pick
/// which one the crown turns), then ✓.
struct SetEditor: View {
    enum Field: Hashable { case weight, reps }

    @Environment(WatchAppModel.self) private var app
    let next: WatchNextSet
    /// Which value the crown changes.
    @State private var field = Field.weight
    @FocusState private var crownFocused: Bool
    @State private var crown = 0.0
    @State private var lastDetent = 0

    var body: some View {
        VStack(spacing: 4) {
            stepperRow(.weight, text: WatchFormat.weight(app.workout.weight ?? next.weight),
                       unit: next.grid.unit.rawValue)
            stepperRow(.reps, text: "\(app.workout.reps ?? next.reps)", unit: "pon.")
            Button {
                app.workout.logSet()
            } label: {
                Label("Potrdi", systemImage: app.workout.isLogging ? "hourglass" : "checkmark")
                    .font(.body.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(Capsule().fill(WatchTheme.accent))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(app.workout.isLogging)
            .accessibilityLabel("Potrdi serijo")
        }
        .focusable()
        .focused($crownFocused)
        .digitalCrownRotation($crown, from: -10_000, through: 10_000, by: 1, sensitivity: .medium,
                              isContinuous: true, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, value in turn(to: value) }
        .onAppear { crownFocused = true }
    }

    private func stepperRow(_ field: Field, text: String, unit: String) -> some View {
        HStack(spacing: 4) {
            stepButton("minus", field: field, steps: -1)
            value(text, unit: unit, field: field)
            stepButton("plus", field: field, steps: 1)
        }
    }

    /// − / +: one step of the value beside it (the crown's step), which the crown then turns too.
    private func stepButton(_ symbol: String, field: Field, steps: Int) -> some View {
        Button {
            self.field = field
            crownFocused = true
            step(field, by: steps)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.bold))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.16)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.stepLabel(field, steps: steps))
    }

    private static func stepLabel(_ field: Field, steps: Int) -> String {
        switch field {
        case .weight: steps > 0 ? "Več teže" : "Manj teže"
        case .reps: steps > 0 ? "Ponovitev več" : "Ponovitev manj"
        }
    }

    private func value(_ text: String, unit: String, field: Field) -> some View {
        Button {
            self.field = field
            crownFocused = true
        } label: {
            VStack(spacing: 0) {
                Text(text).font(.system(.title3, design: .rounded).monospacedDigit().weight(.bold))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8)
                .stroke(self.field == field ? WatchTheme.accent : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(field == .weight ? "Teža \(text) \(unit)" : "\(text) ponovitev")
        .accessibilityHint("Zavrti kronico za spremembo")
    }

    /// One crown detent = one weight step (in kg 1 kg up to 20 kg, then 2.5 kg; `CrownStepper`) or one rep.
    private func turn(to value: Double) {
        let detent = Int(value.rounded())
        let steps = detent - lastDetent
        guard steps != 0 else { return }
        lastDetent = detent
        step(field, by: steps)
    }

    private func step(_ field: Field, by steps: Int) {
        switch field {
        case .weight: app.workout.stepWeight(by: steps)
        case .reps: app.workout.stepReps(by: steps)
        }
    }
}

/// The phone's rest: countdown, +30 s, Preskoči.
struct RestBanner: View {
    @Environment(WatchAppModel.self) private var app
    let rest: WatchRest

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text("Odmor").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                // Counts down, then on past the end ("+0:20") until the next set or Skip.
                TimelineView(.explicit([rest.endsAt])) { context in
                    if context.date < rest.endsAt {
                        Text(timerInterval: Date()...max(Date(), rest.endsAt), countsDown: true)
                    } else {
                        HStack(spacing: 0) {
                            Text("+")
                            Text(timerInterval: rest.endsAt...Date.distantFuture, countsDown: false)
                        }
                    }
                }
                .font(.system(.title2, design: .rounded).monospacedDigit().weight(.bold))
                .foregroundStyle(WatchTheme.accent)
            }
            HStack {
                Button("+30 s") { app.workout.addRest() }
                Button("Preskoči") { app.workout.skipRest() }
            }
            .font(.footnote)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
    }
}

/// The workout runs on the phone but this watch isn't recording it (its session failed or never started): without it
/// Apple Fitness and Strava get no workout with heart rate and calories. "Snemaj" starts it from here.
struct NotRecordingBanner: View {
    @Environment(WatchAppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Ura ne snema", systemImage: "applewatch.slash")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
            if let error = app.recorder.lastError {
                Text(error).font(.caption2).foregroundStyle(.secondary)
            }
            Button("Snemaj") { app.startRecordingNow() }
                .tint(.orange)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.15)))
    }
}
