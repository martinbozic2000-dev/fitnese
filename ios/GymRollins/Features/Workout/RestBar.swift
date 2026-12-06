import GymCore
import SwiftUI

/// Haptic played when a rest runs out on its own (not when skipped), gated by the
/// "Sound + haptic when rest ends" preference.
enum RestFeedback {
    static func onRestCompleted(soundEnabled: Bool) -> SensoryFeedback? { soundEnabled ? .success : nil }
}

/// The rest, in one slim row at the top of the exercise screen (owner, 2026-12-05: always in view while training, no
/// ±15 s or Skip): "Odmor 1:12 / 2:30", a bar that fills as it runs, and the watch's heart rate beside it. Past its
/// end it counts on ("+0:20") in the accent until the next set is logged. `now` is the app's own clock (not the real
/// wall clock `TimelineView` ticks with), so this stays correct under a fixed/injected clock too.
struct RestBar: View {
    let rest: RestTimer
    let now: Date
    /// The watch's heart rate now, nil when there's none (no watch session, or out of reach).
    let heartRate: Int?

    var body: some View {
        HStack(spacing: 10) {
            // One line, never wrapped ("Odmo/r", "+0:/22" with larger text, 2026-12-06): the bar gives way instead.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Odmor").font(.subheadline).foregroundStyle(Theme.textSecondary)
                Text(rest.label(at: now)).font(Theme.number(20)).monospacedDigit()
                    .foregroundStyle(isOver ? Theme.accent : Theme.textPrimary)
                Text("/ \(DurationFormatter.clock(rest.duration))").font(.footnote).foregroundStyle(Theme.textTertiary)
            }
            .lineLimit(1)
            .fixedSize()
            .layoutPriority(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Odmor")
            .accessibilityValue(RestAccessibilityText.value(remaining: remaining))
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("logging.rest")
            ProgressView(value: progress)
                .tint(isOver ? Theme.accent : Theme.accent.opacity(0.85))
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            if let heartRate {
                Label("\(heartRate)", systemImage: "heart.fill")
                    .font(Theme.number(18))
                    .monospacedDigit()
                    .foregroundStyle(Theme.Metric.heartRate)
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
                    .accessibilityLabel("Utrip \(heartRate)")
                    .accessibilityIdentifier("logging.heartRate")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .glassCapsule(interactive: false)
        .onChange(of: wholeSecondsRemaining) { old, new in
            if let text = RestAccessibilityText.announcement(from: old, to: new) {
                AccessibilityNotification.Announcement(text).post()
            }
        }
    }

    private var isOver: Bool { rest.isFinished(at: now) }
    private var remaining: TimeInterval { rest.remaining(at: now) }
    private var wholeSecondsRemaining: Int { Int(remaining.rounded(.up)) }
    /// How much of the rest has gone (full once it's over).
    private var progress: Double {
        guard rest.duration > 0 else { return 1 }
        return min(1, max(0, 1 - remaining / rest.duration))
    }
}
