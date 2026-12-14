import GymCore
import SwiftUI
import UIKit

/// The set table's column widths (header and rows share them): set badge, rest, the two value boxes (flexible), ✓.
enum SetTableLayout {
    static let badge: CGFloat = 40
    static let rest: CGFloat = 54
    static let check: CGFloat = 48
    static let spacing: CGFloat = 6
    static let rowHeight: CGFloat = 48
}

/// The set table's header: "Serija | Odmor | Pon. | kg | ✓" (the value columns follow the exercise mode).
struct SetTableHeader: View {
    let mode: ExerciseMode
    let unit: WeightUnit
    /// The rest column (hidden at accessibility text sizes).
    let showsRest: Bool
    /// The ✓ column (workout only).
    let showsCheck: Bool

    var body: some View {
        HStack(spacing: SetTableLayout.spacing) {
            Text("Serija").frame(width: SetTableLayout.badge)
            if showsRest { Text("Odmor").frame(width: SetTableLayout.rest) }
            ForEach(SetFieldFormat.fields(for: mode, setId: UUID()), id: \.self) { field in
                Text(SetFieldFormat.shortLabel(field, unit: unit)).frame(maxWidth: .infinity)
            }
            if showsCheck {
                Image(systemName: "checkmark").frame(width: SetTableLayout.check)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Theme.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityHidden(true)
    }
}

/// One row of the set table: the set badge (the working set's number, or "WU" / "D" / "CD"; a tap opens the set menu),
/// the rest before the set, two editable boxes whose kind depends on the exercise mode (reps/weight, seconds/weight, or
/// minutes/distance), and ✓ (logs the active set; green on a done one). The active set's row is highlighted.
///
/// Stateless on purpose: the text shown in each box and keyboard focus are owned by the logging
/// screen (`text(for:)` returns a binding to its edit in progress, `SetEdit`; `focus` is its single
/// `@FocusState`), so rebuilding this row after a session update can never reset typing or drop
/// focus, and merely displaying a set never writes it back.
struct SetTimelineRow: View {
    let set: WorkoutSet
    /// 0-based position within the entry, warm-ups included; drives the `logging.set.<index>.*` ids.
    let index: Int
    /// The badge: "WU", the working number (warm-ups, drop sets and cool-downs not counted), "D" or "CD".
    let ordinal: SetOrdinal
    let isActive: Bool
    let mode: ExerciseMode
    let unit: WeightUnit
    /// "Bar + Plates" / "Sled + Plates": what the weight is made of, under the active set's weight; nil for the rest.
    let platesCaption: String?
    let text: (SetField) -> Binding<String>
    var focus: FocusState<SetField?>.Binding
    /// Today's plan before the workout (no done / current status, no ✓ column).
    var isPlanned = false
    /// The rest before this set ("3:00"), nil hides the column; a warm-up or drop set (no rest before it) shows "–".
    var restLabel: String?
    var onRestTap: (() -> Void)?
    /// Logs this set (the active set of a running workout only).
    var onLog: (() -> Void)?
    /// A tap on a logged set's green ✓ (a running workout only): asks to take it back. nil leaves ✓ a plain mark.
    var onReopen: (() -> Void)?
    /// The set menu on the badge (and VoiceOver actions), and swiping the boxes left: nil hides the item and turns
    /// the swipe off.
    var onRemove: (() -> Void)?
    /// The set menu's kinds (warm-up, working, drop set, cool-down); nil leaves only Remove.
    var onSetKind: ((SetKind) -> Void)?
    /// Kinds the menu offers but can't take now (e.g. the last working set), shown disabled.
    var canSetKind: (SetKind) -> Bool = { _ in true }
    /// Any change closes the row's open Delete button (the screen scrolled, or a box took focus).
    var swipeCloser = 0
    /// Where the set ends (to failure / 1–2 in reserve), marked in the corner of its reps box while it is still to do;
    /// nil for warm-ups and cool-downs.
    var effort: EffortTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: SetTableLayout.spacing) {
                badge
                if let restLabel { restCell(restLabel) }
                HStack(spacing: SetTableLayout.spacing) {
                    ForEach(SetFieldFormat.fields(for: mode, setId: set.id), id: \.self) { field in
                        box(field)
                    }
                }
                .swipeToDelete(identifier: "logging.set.\(index).delete", closing: swipeCloser, onDelete: onRemove)
                if !isPlanned { checkCell }
            }
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, isPlanned ? 0 : SetTableLayout.check + SetTableLayout.spacing)
            }
        }
        .padding(isActive ? 6 : 0)
        .background {
            if isActive {
                RoundedRectangle(cornerRadius: 14).fill(Theme.accent.opacity(0.12))
            }
        }
        .padding(.horizontal, isActive ? -6 : 0)
    }

    private var summary: String {
        SetAccessibilityText.rowLabel(set: set, ordinal: ordinal, mode: mode, unit: unit, isActive: isActive,
                                      isPlanned: isPlanned)
    }

    private var ordinalName: String {
        switch ordinal {
        case .warmup(let n): "ogrevalna serija \(n)"
        case .working(let n): "serija \(n)"
        case .drop(let n): "drop set \(n)"
        case .cooldown(let n): "ohlajanje \(n)"
        }
    }

    /// No rest comes before a warm-up or drop set.
    private var restsBefore: Bool { self.set.kind.restsBefore }

    private var caption: String? {
        guard isActive, mode == .reps || mode == .time else { return nil }
        if let platesCaption { return platesCaption }
        return set.multiplier == 2 ? "Na roko" : nil
    }

    /// "WU" / "1" / "D" / "CD": marks in the record color, the active set's number in the accent. A tap opens the set
    /// menu (kind, remove). The badge carries the row's spoken summary ("Set 1, 8 reps, 140 pounds, done"), read before
    /// the editable boxes.
    @ViewBuilder
    private var badge: some View {
        if onSetKind == nil && onRemove == nil {
            badgeFace
                .accessibilityLabel(summary)
                .accessibilityIdentifier("logging.set.\(index).summary")
        } else {
            Menu {
                if let onSetKind {
                    ForEach(SetKind.allCases, id: \.self) { kind in
                        Button { onSetKind(kind) } label: {
                            if set.kind == kind {
                                Label(kind.title, systemImage: "checkmark")
                            } else {
                                Text(kind.title)
                            }
                        }
                        .disabled(!canSetKind(kind))
                        .accessibilityIdentifier("logging.set.kind.\(kind.rawValue)")
                    }
                }
                if let onRemove {
                    Divider()
                    Button("Odstrani serijo", systemImage: "trash", role: .destructive, action: onRemove)
                        .accessibilityIdentifier("logging.set.remove")
                }
            } label: {
                badgeFace
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel(summary)
            .accessibilityHint("Vrsta serije")
            .accessibilityIdentifier("logging.set.\(index).summary")
        }
    }

    private var badgeFace: some View {
        Text(ordinal.badge)
            .font(Theme.number(ordinal.workingPosition == nil ? 15 : 17, heavy: true))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(Self.badgeText(isActive: isActive, warmup: set.kind != .working, done: set.done))
            .frame(width: SetTableLayout.badge, height: SetTableLayout.rowHeight)
            .background(isActive ? Theme.accent.opacity(0.18) : Theme.cardInner, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
    }

    /// The badge's "WU" / "1": a mark (warm-up, drop set, cool-down: `warmup`) in the record color, the active set's
    /// number in the accent, done ones white, the rest secondary (system gray, `textTertiary`, is only 4.3:1 on
    /// `cardInner`).
    static func badgeText(isActive: Bool, warmup: Bool = false, done: Bool = false) -> Color {
        if warmup { return Theme.record }
        if isActive { return Theme.accent }
        return done ? Theme.textPrimary : Theme.textSecondary
    }

    private func restCell(_ label: String) -> some View {
        Button { onRestTap?() } label: {
            Text(restsBefore ? label : "–")
                .font(Theme.number(15))
                .foregroundStyle(isActive ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: SetTableLayout.rest, height: SetTableLayout.rowHeight)
                .background(Theme.cardInner, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(onRestTap == nil || !restsBefore)
        .accessibilityLabel(restsBefore ? "Odmor \(label)" : "Brez odmora")
        .accessibilityIdentifier("logging.set.\(index).rest")
    }

    @ViewBuilder
    private var checkCell: some View {
        if set.done, let onReopen {
            Button(action: onReopen) { doneMark }
                .buttonStyle(.plain)
                .accessibilityLabel("Opravljeno")
                .accessibilityHint("Odstrani kljukico")
                .accessibilityIdentifier("logging.set.\(index).done")
        } else if set.done {
            doneMark
                .accessibilityLabel("Opravljeno")
                .accessibilityIdentifier("logging.set.\(index).done")
        } else if let onLog {
            Button(action: onLog) {
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .black))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: SetTableLayout.check, height: SetTableLayout.rowHeight)
                    .background(Theme.primaryFill, in: .rect(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Potrdi \(ordinalName)")
            .accessibilityIdentifier("logging.set.\(index).log")
        } else {
            Image(systemName: "checkmark")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: SetTableLayout.check, height: SetTableLayout.rowHeight)
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.divider, lineWidth: 1) }
                .accessibilityHidden(true)
        }
    }

    private var doneMark: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 17, weight: .black))
            .foregroundStyle(Theme.success)
            .frame(width: SetTableLayout.check, height: SetTableLayout.rowHeight)
            .background(Theme.successFill, in: .rect(cornerRadius: 12))
    }

    private func box(_ field: SetField) -> some View {
        let label = SetFieldFormat.label(field, warmup: set.warmup, unit: unit)
        return TextField(label, text: text(field))
            .keyboardType(SetFieldFormat.isDecimal(field) ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .font(Theme.number(20, heavy: isActive))
            .foregroundStyle(!isActive && set.done ? Theme.textSecondary : Theme.textPrimary)
            .padding(.horizontal, 4)
            // Minimum (not fixed) heights so scaled text never clips.
            .frame(maxWidth: .infinity, minHeight: SetTableLayout.rowHeight)
            .background(isActive ? Theme.background : Theme.cardInner, in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isActive ? Theme.accent : Color.clear, lineWidth: isActive ? 1.5 : 0)
            }
            .overlay(alignment: .topTrailing) {
                if let mark = effortMark(field) { EffortMark(target: mark).padding(4) }
            }
            .swipeToDeleteTarget() // the Delete button is one box tall, level with the boxes
            .focused(focus, equals: field)
            .accessibilityLabel("\(label), \(ordinalName)" + (effortMark(field).map { ", \($0.title)" } ?? ""))
            .accessibilityIdentifier("logging.set.\(index).\(field.identifierSuffix)")
    }
}

extension SetTimelineRow {
    /// The effort mark goes on the reps box of a set still to do.
    fileprivate func effortMark(_ field: SetField) -> EffortTarget? {
        guard case .reps = field, !set.done else { return nil }
        return effort
    }
}

/// The small mark in a reps box: a flame for "to failure", a half shield for "1–2 in reserve".
struct EffortMark: View {
    let target: EffortTarget

    var body: some View {
        Image(systemName: target.symbol)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(target == .failure ? Theme.record : Theme.textSecondary)
            .accessibilityHidden(true)
    }
}

/// Under the set table: what the marks in the reps boxes mean ("🔥 do odpovedi · 1–2 v rezervi").
struct EffortLegend: View {
    let targets: [EffortTarget]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(targets, id: \.self) { target in
                HStack(spacing: 4) {
                    EffortMark(target: target)
                    Text(target.title)
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(Theme.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityHidden(true)
        .accessibilityIdentifier("logging.effortLegend")
    }
}

/// Hexagon badge shape (matches the mockup's clip-path hexagon).
struct HexagonShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.25, y: 0))
        p.addLine(to: CGPoint(x: w * 0.75, y: 0))
        p.addLine(to: CGPoint(x: w, y: h * 0.5))
        p.addLine(to: CGPoint(x: w * 0.75, y: h))
        p.addLine(to: CGPoint(x: w * 0.25, y: h))
        p.addLine(to: CGPoint(x: 0, y: h * 0.5))
        p.closeSubpath()
        return p
    }
}
