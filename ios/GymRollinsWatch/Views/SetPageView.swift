import GymWatchLink
import SwiftUI

/// The middle page of a running workout, one clean list like Motra's (owner, 2026-12-03): the rest on top while
/// resting, then every exercise in order, a finished one at the very bottom (2026-12-06). The shown one is open: its
/// done sets with a green ✓, the next one as a card
/// (tap it to change reps or weight, ✓ logs it as it stands), the rest dimmed, and "+ Serija". The other exercises
/// are a name with a dash per set; a tap shows that one.
struct SetPageView: View {
    @Environment(WatchAppModel.self) private var app
    let workout: WatchWorkout
    /// The set whose window (`SetEditorSheet`) is open; the pages view presents it.
    @Binding var editing: EditedSet?

    struct EditedSet: Identifiable { let id: UUID }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    RestBanner(rest: app.workout.runningRest)
                    if !app.recorder.status.isRunning && !app.recorder.isBusy { NotRecordingBanner() }
                    RecognitionRow()
                    if let exercises = workout.exercises, !exercises.isEmpty {
                        ForEach(exercises.doneLast(shown: app.workout.shownEntryId)) { exercise in
                            if exercise.id == app.workout.shownEntryId {
                                shownExercise(name: exercise.name).id(exercise.id)
                            } else {
                                ExerciseRowView(exercise: exercise) { app.workout.show(entryId: exercise.id) }
                                    .id(exercise.id)
                            }
                        }
                    } else {
                        // A phone build without the exercise list: the shown exercise only.
                        shownExercise(name: workout.exerciseName ?? workout.next?.exerciseName ?? workout.name)
                    }
                    if workout.next == nil {
                        Text(workout.status).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Another exercise is shown (a tap here, or the phone moved on): bring it to the top.
            .onChange(of: app.workout.shownEntryId) { _, shown in
                guard let shown else { return }
                withAnimation { proxy.scrollTo(shown, anchor: .top) }
            }
        }
    }

    /// The open exercise: its name, its sets and "+ Serija".
    private func shownExercise(name: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.headline).lineLimit(2).minimumScaleFactor(0.85)
                .padding(.top, 2)
            if let rows = workout.sets, !rows.isEmpty {
                ForEach(rows) { row in
                    if row.id == workout.next?.setId, let next = workout.next {
                        NextSetCard(next: next, label: row.label, doubleTap: editing == nil) {
                            editing = EditedSet(id: next.setId)
                        }
                    } else {
                        SetRowView(row: row)
                    }
                }
            } else if let next = workout.next {
                NextSetCard(next: next, label: nil, doubleTap: editing == nil) { editing = EditedSet(id: next.setId) }
            }
            Button { app.workout.addSet() } label: {
                Label("Serija", systemImage: "plus")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .disabled(app.workout.shownEntryId == nil)
            .accessibilityLabel("Dodaj serijo")
        }
        .padding(.bottom, 4)
    }
}

/// An exercise that isn't open: its name and a dash per set (green once done). A tap shows it.
struct ExerciseRowView: View {
    let exercise: WatchExerciseRow
    let action: () -> Void

    /// More sets than this show as "5/12".
    private static let maxDashes = 8

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(exercise.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    .foregroundStyle(allDone ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                if exercise.totalSets > Self.maxDashes {
                    Text("\(exercise.doneSets)/\(exercise.totalSets)").font(.caption2).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 3) {
                        ForEach(0..<exercise.totalSets, id: \.self) { index in
                            Capsule()
                                .fill(index < exercise.doneSets ? WatchTheme.success : Color.white.opacity(0.3))
                                .frame(width: 12, height: 3)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(exercise.name), \(exercise.doneSets) od \(exercise.totalSets) serij")
    }

    private var allDone: Bool { exercise.totalSets > 0 && exercise.doneSets >= exercise.totalSets }
}

/// A set that isn't next: its number (or WU / D / CD), "8 × 100 kg", and a green ✓ once done.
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
            if !row.done, let effort = row.effort {
                Image(systemName: effort.symbol).font(.caption2.weight(.bold))
                    .foregroundStyle(effort == .failure ? WatchTheme.warmup : .secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "checkmark").font(.footnote.weight(.black))
                .foregroundStyle(row.done ? WatchTheme.success : Color.white.opacity(0.18))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .opacity(row.done ? 1 : 0.75)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Serija \(row.label), \(row.detail)" + (row.done ? ", opravljena" : "")
                            + (!row.done ? row.effort.map { ", \($0.title)" } ?? "" : ""))
    }
}

/// Beside the next set's title: "🔥 DO ODPOVEDI" or "1–2 V REZERVI".
struct EffortBadge: View {
    let effort: WatchEffort

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: effort.symbol)
            Text(effort.title.uppercased())
        }
        .foregroundStyle(effort == .failure ? WatchTheme.warmup : Color.white.opacity(0.8))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityHidden(true)
    }
}

/// The set to do: "» Serija 2", "8 × 25 kg" and ✓ (logs it as shown). A tap on the card opens the editor. ✓ is also
/// the screen's double-tap action (`DoubleTapArming`), unless the editor is open over it (`doubleTap` false).
struct NextSetCard: View {
    @Environment(WatchAppModel.self) private var app
    let next: WatchNextSet
    let label: String?
    var doubleTap = true
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if next.canLog { onEdit() }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(title)
                        // The reps below are the ones the watch counted, not the planned ones.
                        if isCounted { Image(systemName: "waveform.path").accessibilityLabel("prešteto") }
                        if let effort = next.effort { EffortBadge(effort: effort) }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WatchTheme.accent)
                    Text(detail)
                        .font(.system(.title3, design: .rounded).monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if !next.canLog {
                        Text("Zapiši na iPhonu").font(.caption2).foregroundStyle(.white.opacity(0.8))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(detail)" + (isCounted ? ", ponovitve preštete" : "")
                                + (next.effort.map { ", \($0.title)" } ?? ""))
            .accessibilityHint("Odpri za spremembo ponovitev ali teže")
            if next.canLog {
                DoubleTapArming { armed in
                    Button { app.logSetWithHaptic() } label: {
                        Image(systemName: app.workout.isLogging ? "hourglass" : "checkmark")
                            .font(.body.weight(.black))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(WatchTheme.primaryFill))
                    }
                    .buttonStyle(.plain)
                    .disabled(app.workout.isLogging)
                    .accessibilityLabel("Potrdi serijo")
                    .doubleTapAction(isEnabled: armed && doubleTap)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(WatchTheme.accent.opacity(0.6), lineWidth: 1.5))
    }

    /// What ✓ would log: the reps and weight as they stand (changed in the editor or not).
    private var detail: String {
        guard next.canLog else { return next.setDetail }
        let reps = app.workout.reps ?? next.reps
        let weight = app.workout.weight ?? next.weight
        guard weight > 0 else { return "\(reps) pon." }
        return "\(reps) \u{00D7} \(WatchFormat.weight(weight)) \(next.grid.unit.rawValue)"
    }

    private var title: String { SetTitle.of(label: label, fallback: next.setLabel) }

    private var isCounted: Bool { next.canLog && app.workout.showsCountedReps }
}

/// Rebuilds its content when the double tap arms (`WatchWorkoutModel.doubleTapArmsAt`): the gesture is off while
/// the rest counts down and comes on by itself when it is over, with nothing else on screen changing then.
struct DoubleTapArming<Content: View>: View {
    @Environment(WatchAppModel.self) private var app
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        // A second entry a moment later: the first can be delivered a hair before its own date.
        let armsAt = app.workout.doubleTapArmsAt ?? .distantPast
        TimelineView(.explicit([armsAt, armsAt.addingTimeInterval(1)])) { _ in
            content(app.workout.isDoubleTapArmed(at: Date()))
        }
    }
}

extension View {
    /// Makes this control what a double tap does on this screen (thumb and index finger pinched twice: Apple Watch
    /// Series 9, Ultra 2 and later, on watchOS 11 or later). Older watches and systems ignore it.
    @ViewBuilder
    func doubleTapAction(isEnabled: Bool) -> some View {
        if #available(watchOS 11.0, *) {
            handGestureShortcut(.primaryAction, isEnabled: isEnabled)
        } else {
            self
        }
    }
}

enum SetTitle {
    /// "Serija 2", "Ogrevanje", "Drop set", "Ohlajanje".
    static func of(label: String?, fallback: String) -> String {
        guard let label else { return fallback }
        switch label {
        case "WU", "W": return "Ogrevanje"
        case "D": return "Drop set"
        case "CD": return "Ohlajanje"
        default: return "Serija \(label)"
        }
    }
}

/// The set's own screen (Motra's): the exercise, reps and weight each between − and + (and on the Digital Crown: tap
/// a number to pick which one it turns), and a green Potrdi. Closes when the set is logged or another becomes next.
/// Opened with a tap on the set's card — or by itself once the watch has counted a set's reps and they have stopped
/// (owner, 2026-12-10): then the reps are the counted ones ("PREŠTETO" under them) and wait to be confirmed.
/// ‹ and › beside the exercise's name change the exercise, for a set done out of order (owner, 2026-12-22): the window
/// stays open on that exercise's next set, with the same reps and its own weight.
struct SetEditorSheet: View {
    enum Field: Hashable { case reps, weight }

    @Environment(WatchAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The set it shows: the one it was opened for, then those of the exercises picked in it.
    @State private var setId: UUID
    /// Which value the crown changes.
    @State private var field = Field.reps
    @FocusState private var crownFocused: Bool
    @State private var crown = 0.0
    @State private var lastDetent = 0

    init(setId: UUID) { _setId = State(initialValue: setId) }

    var body: some View {
        Group {
            if let next = app.workout.next, next.setId == setId || app.workout.isChangingExercise {
                editor(next)
            } else {
                Color.clear
            }
        }
        .onChange(of: app.workout.next?.setId) { _, shown in
            guard let shown, shown != setId else {
                if shown == nil { dismiss() }
                return
            }
            if app.workout.isChangingExercise || shown == app.workout.movedToSetId {
                setId = shown
            } else {
                dismiss()
            }
        }
        .onAppear {
            if app.workout.next?.setId != setId { dismiss() }
        }
    }

    private func editor(_ next: WatchNextSet) -> some View {
        ScrollView {
            VStack(spacing: 6) {
                exerciseRow(app.workout.windowExerciseName ?? next.exerciseName)
                if let notice = app.workout.notice { // the arrows need the phone in reach
                    Text(notice).font(.caption2).foregroundStyle(.orange)
                }
                RecognitionRow()
                stepperRow(.reps, text: "\(app.workout.reps ?? next.reps)",
                           unit: app.workout.showsCountedReps ? "PREŠTETO" : "PON.")
                stepperRow(.weight, text: WatchFormat.weight(app.workout.weight ?? next.weight),
                           unit: next.grid.unit.rawValue.uppercased())
                DoubleTapArming { armed in
                    Button {
                        app.logSetWithHaptic()
                        dismiss()
                    } label: {
                        Text("Potrdi serijo")
                            .font(.body.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(Capsule().fill(WatchTheme.confirm))
                    }
                    .buttonStyle(.plain)
                    .disabled(app.workout.isLogging || app.workout.isChangingExercise)
                    .doubleTapAction(isEnabled: armed)
                }
                .padding(.top, 2)
            }
            .focusable()
            .focused($crownFocused)
            .digitalCrownRotation($crown, from: -10_000, through: 10_000, by: 1, sensitivity: .medium,
                                  isContinuous: true, isHapticFeedbackEnabled: true)
            .onChange(of: crown) { _, value in turn(to: value) }
            .onAppear { crownFocused = true }
        }
    }

    /// ‹ name ›; just the name when the workout has no other exercise with a set left.
    private func exerciseRow(_ name: String) -> some View {
        HStack(spacing: 4) {
            if app.workout.canChangeExercise { exerciseButton(.previous) }
            Text(name)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .opacity(app.workout.isChangingExercise ? 0.6 : 1)
            if app.workout.canChangeExercise { exerciseButton(.next) }
        }
    }

    private func exerciseButton(_ direction: WatchDirection) -> some View {
        Button { app.workout.changeExercise(direction) } label: {
            Image(systemName: direction == .next ? "chevron.right" : "chevron.left")
                .font(.body.weight(.bold))
                .foregroundStyle(WatchTheme.accent)
                .frame(width: 34, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(direction == .next ? "Naslednja vaja" : "Prejšnja vaja")
    }

    private func stepperRow(_ field: Field, text: String, unit: String) -> some View {
        HStack(spacing: 6) {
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
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.white.opacity(0.14)))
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
                Text(unit).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 9)
                .stroke(self.field == field ? WatchTheme.accent : Color.clear, lineWidth: 1.5))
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

/// What the watch made of the motion (`WatchWorkoutModel.recognition`): "Delaš Cable Low Fly?" with Da and Ne when it
/// isn't sure, or "Zaznano: Cable Low Fly" with "Ni ta vaja" once it opened that exercise by itself. Nothing otherwise.
struct RecognitionRow: View {
    @Environment(WatchAppModel.self) private var app

    var body: some View {
        if let recognition = app.workout.recognition, let name = app.workout.recognizedName {
            VStack(alignment: .leading, spacing: 4) {
                switch recognition {
                case .suggested:
                    Text("Delaš \(name)?").font(.footnote.weight(.semibold)).lineLimit(2)
                    HStack(spacing: 6) {
                        button("Da", tint: WatchTheme.success) { app.workout.acceptSuggestion() }
                        button("Ne", tint: .white) { app.workout.declineSuggestion() }
                    }
                case .opened:
                    Label("Zaznano: \(name)", systemImage: "waveform.path")
                        .font(.footnote.weight(.semibold)).lineLimit(2)
                    button("Ni ta vaja", tint: .white) { app.workout.undoOpened() }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(WatchTheme.accent.opacity(0.18)))
        }
    }

    private func button(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.footnote.weight(.bold)).foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(Capsule().fill(tint.opacity(0.2)))
        }
        .buttonStyle(.plain)
        .disabled(app.workout.isChangingExercise)
    }
}

/// Always on top of the sets while training (owner, 2026-12-05): the rest left ("1:12"; past its end "+0:20" in
/// amber, until the next set is logged) and the heart rate, in one row. No rest buttons. Before the first set (no rest
/// yet) just the heart rate.
struct RestBanner: View {
    @Environment(WatchAppModel.self) private var app
    let rest: WatchRest?

    var body: some View {
        HStack(spacing: 6) {
            if let rest {
                Text("Odmor").font(.footnote).foregroundStyle(.secondary)
                // Counts down, then on past the end ("+0:20") until the next set. Drawn from the clock every second:
                // a counting-up Text(timerInterval:) started at the end stayed at "+0:00" on the watch (2026-12-06).
                TimelineView(.periodic(from: rest.startedAt, by: 1)) { context in
                    let shown = WatchFormat.rest(endsAt: rest.endsAt, at: context.date)
                    Text(shown.text)
                        .foregroundStyle(shown.isOver ? WatchTheme.warmup : .white)
                        .contentTransition(.identity)
                }
                .font(.system(.title3, design: .rounded).monospacedDigit().weight(.bold))
                .accessibilityLabel("Odmor")
            }
            Spacer(minLength: 0)
            HStack(spacing: 3) {
                Image(systemName: "heart.fill").font(.footnote)
                Text(app.recorder.heartRate.map { "\(Int($0.rounded()))" } ?? "--")
                    .font(.system(.title3, design: .rounded).monospacedDigit().weight(.semibold))
            }
            .foregroundStyle(WatchTheme.heartRate)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(app.recorder.heartRate.map { "Utrip \(Int($0.rounded()))" } ?? "Utrip ni znan")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(0.1)))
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
