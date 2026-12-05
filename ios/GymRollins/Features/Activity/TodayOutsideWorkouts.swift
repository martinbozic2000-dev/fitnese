import GymCore
import SwiftUI

/// What the owner did outside the gym in the last day and a half (owner, 2026-12-05: football, runs, rides, walks
/// didn't show anywhere on Today): one row each, the kind, its length, average heart rate and calories, and the
/// muscles it worked hardest by how hard the heart worked (`OutsideMuscleLoad`), which the recovery map above also
/// counts. Hidden while "Workouts from other apps" is off or there's nothing recent.
struct TodayOutsideWorkouts: View {
    /// Outside workouts that ended this long ago or later show.
    static let window: TimeInterval = 36 * 3_600

    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let now = env.now()
        let all = env.resolvedActivities().shown
        let recent = all.filter { now.timeIntervalSince($0.endedAt) <= Self.window && $0.endedAt <= now }
        if !recent.isEmpty {
            let maxHr = OutsideMuscleLoad.maxHr(all)
            VStack(alignment: .leading, spacing: 8) {
                Text("Izven fitnesa").font(.headline).foregroundStyle(Theme.textPrimary)
                ForEach(recent) { activity in row(activity, maxHr: maxHr) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
            .accessibilityIdentifier("today.outside")
        }
    }

    private func row(_ activity: HealthActivity, maxHr: Double) -> some View {
        let groups = OutsideMuscleLoad.hardestGroups(activity, maxHr: maxHr)
        return HStack(alignment: .top, spacing: 12) {
            MetricIcon(symbol: ActivityText.symbol(activity))
            VStack(alignment: .leading, spacing: 2) {
                Text(ActivityText.title(activity)).font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(Self.numbers(activity)).font(.footnote).foregroundStyle(Theme.textSecondary)
                if !groups.isEmpty {
                    Text("Obremenitev: " + groups.map { MuscleNameSl.of($0).lowercased() }.joined(separator: ", "))
                        .font(.footnote)
                        .foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// "53 min · ♥ 130 · 490 kcal".
    static func numbers(_ activity: HealthActivity) -> String {
        var parts = ["\(activity.minutes) min"]
        if let avg = activity.avgHr { parts.append("\u{2665} \(avg)") }
        if let kcal = activity.kcal { parts.append("\(Int(kcal.rounded())) kcal") }
        return parts.joined(separator: " \u{00B7} ")
    }
}
