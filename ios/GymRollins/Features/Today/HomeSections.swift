import GymCore
import SwiftUI

/// Muscle group names on the home screen.
enum MuscleNameSl {
    static func of(_ group: MuscleGroup) -> String {
        switch group {
        case .chest: "Prsa"
        case .shoulders: "Rame"
        case .traps: "Trapez"
        case .upperBack: "Zgornji hrbet"
        case .lats: "Široki hrbtni"
        case .lowerBack: "Spodnji hrbet"
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .forearms: "Podlakti"
        case .abs: "Trebušne"
        case .glutes: "Zadnjica"
        case .quads: "Sprednja stegna"
        case .hamstrings: "Zadnja stegna"
        case .calves: "Meča"
        case .adductors: "Primikalke"
        case .abductors: "Odmikalke"
        }
    }

    /// The word under the recovery percent, by the same thresholds as the colours (`RecoveryStatus`): "57 %" alone
    /// read as "obnovljeno" though the muscle was only partly back (owner, 2026-12-05).
    static func status(_ status: RecoveryStatus) -> String {
        switch status {
        case .fresh: "obnovljeno"
        case .recovering: "v obnovi"
        case .fatigued: "utrujeno"
        }
    }

    /// "Prsa, triceps in 2 več": the first two, then how many more.
    static func line(_ groups: [MuscleGroup]) -> String {
        let names = groups.prefix(2).enumerated().map { $0.offset == 0 ? of($0.element) : of($0.element).lowercased() }
        let rest = groups.count - names.count
        return names.joined(separator: ", ") + (rest > 0 ? " in \(rest) več" : "")
    }

    /// "zadnjič danes", "zadnjič včeraj", "zadnjič pred 2 dnevoma", "zadnjič pred 5 dnevi", "še ni trenirano".
    static func lastTrained(_ date: Date?, now: Date, calendar: Calendar = .current) -> String {
        guard let date else { return "še ni trenirano" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return "zadnjič danes"
        case 1: return "zadnjič včeraj"
        case 2: return "zadnjič pred 2 dnevoma"
        default: return "zadnjič pred \(days) dnevi"
        }
    }
}

/// Swipe through the muscle groups (most recovered first): an arc filled to the group's recovery, its name, the
/// percent and when it was last trained.
struct RecoveryCarousel: View {
    let recovery: [MuscleRecovery]
    let now: Date
    @State private var page = 0

    private var groups: [MuscleRecovery] {
        recovery.sorted { $0.percent != $1.percent ? $0.percent > $1.percent : $0.group.rawValue < $1.group.rawValue }
    }

    var body: some View {
        TabView(selection: $page) {
            ForEach(Array(groups.enumerated()), id: \.element.group) { index, item in
                gauge(item).tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .frame(height: 250)
        .accessibilityIdentifier("home.recovery")
    }

    private func gauge(_ item: MuscleRecovery) -> some View {
        let tint = RecoveryPalette.tint(item.status)
        return ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(tint.opacity(0.2), style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * Double(item.percent) / 100)
                .stroke(tint, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(135))
            VStack(spacing: 2) {
                Text(MuscleNameSl.of(item.group)).font(.title3.weight(.semibold))
                Text("\(item.percent) %").font(Theme.number(44, heavy: true))
                Text(MuscleNameSl.status(item.status)).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                Text(MuscleNameSl.lastTrained(item.lastTrained, now: now))
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
                    .padding(.top, 4)
            }
            .foregroundStyle(Theme.textPrimary)
        }
        .frame(width: 200, height: 200)
        .padding(.bottom, 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(MuscleNameSl.of(item.group)), \(item.percent) %, \(MuscleNameSl.status(item.status)), "
            + MuscleNameSl.lastTrained(item.lastTrained, now: now))
    }
}

/// "Moj teden": Monday to Sunday with the days trained, the weeks in a row with a workout and this week's workouts
/// (no target). A tap opens the training calendar.
struct MyWeekCard: View {
    let days: [(date: Date, trained: Bool)]
    let streak: Int
    let workouts: Int
    let now: Date
    let open: () -> Void

    private static let names = ["PON", "TOR", "SRE", "ČET", "PET", "SOB", "NED"]

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Moj teden").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textTertiary)
                }
                HStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                        dayCell(index: index, date: day.date, trained: day.trained).frame(maxWidth: .infinity)
                    }
                }
                Divider().overlay(Theme.divider)
                HStack {
                    stat(icon: "bolt.fill", tint: Theme.record, value: "\(streak)",
                         label: streak == 1 ? "teden zapored" : "tednov zapored")
                    Spacer()
                    stat(icon: "dumbbell.fill", tint: Theme.accent, value: "\(workouts)",
                         label: workouts == 1 ? "trening ta teden" : "treningov ta teden")
                }
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(14)
            .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.week")
    }

    private func dayCell(index: Int, date: Date, trained: Bool) -> some View {
        let isToday = Calendar.current.isDate(date, inSameDayAs: now)
        return VStack(spacing: 4) {
            ZStack {
                if trained {
                    Circle().fill(Color.white)
                    Image(systemName: "dumbbell.fill").font(.caption).foregroundStyle(.black)
                } else {
                    Circle().fill(Theme.cardInner)
                    Text("\(Calendar.current.component(.day, from: date))").font(.footnote.weight(.semibold))
                }
                if isToday { Circle().strokeBorder(Theme.accent, lineWidth: 1.5) }
            }
            .frame(width: 34, height: 34)
            Text(Self.names[index]).font(.caption2.weight(.semibold))
                .foregroundStyle(isToday ? Theme.accent : Theme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Self.names[index]) \(trained ? "trening" : "brez treninga")")
    }

    private func stat(icon: String, tint: Color, value: String, label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(value).font(Theme.number(24, heavy: true))
            Text(label).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One saved workout on the home screen: its muscles on the body, how recovered they are, its name, muscles and
/// about how long it takes.
struct RoutineCard: View {
    let routine: Routine
    let readiness: Int?
    let muscles: (primary: Set<MuscleGroup>, secondary: Set<MuscleGroup>)
    let minutes: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                HStack(spacing: 4) {
                    ForEach([BodySide.front, .back], id: \.self) { side in
                        BodyMapView(side: side) { group in
                            if muscles.primary.contains(group) { return MuscleRole.target.color }
                            return muscles.secondary.contains(group) ? MuscleRole.secondary.color : MuscleRole.none.color
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 120)
                .background(Theme.cardInner, in: .rect(cornerRadius: 14))
                if let readiness {
                    Label("\(readiness) %", systemImage: "heart.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(readiness >= 90 ? Theme.success : Theme.record)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Theme.background.opacity(0.7), in: .capsule)
                        .padding(6)
                }
            }
            Text(routine.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
            Text(MuscleNameSl.line(MuscleGroup.allCases.filter(muscles.primary.contains)))
                .font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
            Text(minutes >= 60 ? "~\(minutes / 60) h\(minutes % 60 > 0 ? " \(minutes % 60) min" : "")" : "~\(minutes) min")
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.record)
        }
        .frame(width: 160)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.routine.\(routine.name)")
    }
}
