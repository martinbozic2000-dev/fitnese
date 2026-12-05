import GymCore
import SwiftUI

/// How an exercise works one muscle group, which decides its colour on the exercise's body map: the prime mover
/// (weight 1), a synergist that does real work (0.5) or a helper (0.25), as `MuscleInvolvement` weighs them.
enum MuscleRole: Equatable {
    case target, secondary, helper, none

    /// The role of `group` in an exercise's contributions: primary wins, then the weight decides.
    static func of(_ group: MuscleGroup, in contributions: [MuscleContribution]) -> MuscleRole {
        guard let match = contributions.first(where: { $0.group == group }) else { return .none }
        if match.isPrimary { return .target }
        return match.weight >= 0.5 ? .secondary : .helper
    }

    var color: Color {
        switch self {
        case .target: Theme.accent
        case .secondary: RecoveryPalette.muscle.mix(with: Theme.record, by: 0.75)
        case .helper: RecoveryPalette.muscle.mix(with: Theme.record, by: 0.4)
        case .none: RecoveryPalette.muscle
        }
    }

    var title: String {
        switch self {
        case .target: "Glavna"
        case .secondary: "Pomožna"
        case .helper: "Pomaga"
        case .none: ""
        }
    }
}

/// One muscle group's line under the exercise's body map.
struct MuscleShare: Equatable {
    let group: MuscleGroup
    let role: MuscleRole
    /// The group's share of the exercise's total involvement, 0…100.
    let percent: Int
}

/// The exercise's muscles (owner, 2026-12-05: "like Motra, tap an exercise and see exactly which muscles work"): the
/// front and back figures coloured by role, a key, and every worked group with its role and share. Uses the same
/// weights as recovery (`MuscleInvolvement`), so the screen shows the muscles the app actually counts. Draws nothing
/// when the exercise works no group (cardio, an unknown target).
struct ExerciseMuscleMap: View {
    let exercise: Exercise

    var body: some View {
        let contributions = MuscleInvolvement.of(exercise)
        if !contributions.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 10) {
                    HStack(spacing: 16) {
                        ForEach([BodySide.front, .back], id: \.self) { side in
                            BodyMapView(side: side) { MuscleRole.of($0, in: contributions).color }
                        }
                    }
                    .frame(height: 260)
                    key(Self.keyRoles(contributions))
                }
                .frame(maxWidth: .infinity)
                .padding(14)
                .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.label(contributions))
                .accessibilityIdentifier("detail.muscleMap")
                let shares = Self.shares(contributions)
                section("Glavne mišice", shares.filter { $0.role == .target })
                section("Pomožne mišice", shares.filter { $0.role != .target })
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ shares: [MuscleShare]) -> some View {
        if !shares.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(text: title)
                ForEach(shares, id: \.group) { row($0) }
            }
        }
    }

    private func row(_ share: MuscleShare) -> some View {
        HStack(spacing: 10) {
            Circle().fill(share.role.color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(MuscleNameSl.of(share.group)).font(.body.weight(.semibold))
                Text(share.role.title).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            .frame(width: 130, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.cardInner)
                    Capsule().fill(share.role.color)
                        .frame(width: proxy.size.width * CGFloat(share.percent) / 100)
                }
            }
            .frame(height: 8)
            Text("\(share.percent) %").font(Theme.number(15, heavy: true))
                .frame(width: 48, alignment: .trailing)
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.card, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(MuscleNameSl.of(share.group)), \(share.role.title.lowercased()), \(share.percent) %")
    }

    private func key(_ roles: [MuscleRole]) -> some View {
        HStack(spacing: 12) {
            ForEach(roles, id: \.title) { role in
                HStack(spacing: 4) {
                    Circle().fill(role.color).frame(width: 8, height: 8)
                    Text(role.title)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.textSecondary)
    }

    /// The roles the key explains, in order, only those the map uses.
    nonisolated static func keyRoles(_ contributions: [MuscleContribution]) -> [MuscleRole] {
        let used = Set(contributions.map { MuscleRole.of($0.group, in: contributions) }.map(\.title))
        return [MuscleRole.target, .secondary, .helper].filter { used.contains($0.title) }
    }

    /// Every worked group, prime movers first then by weight, with its share of the total weight. The percents are
    /// rounded and may not add up to exactly 100.
    nonisolated static func shares(_ contributions: [MuscleContribution]) -> [MuscleShare] {
        let total = contributions.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return [] }
        return contributions
            .sorted { $0.isPrimary != $1.isPrimary ? $0.isPrimary : $0.weight > $1.weight }
            .map { MuscleShare(group: $0.group, role: MuscleRole.of($0.group, in: contributions),
                               percent: Int((100 * $0.weight / total).rounded())) }
    }

    /// "Dela prsa; pomagajo tudi triceps, rame".
    nonisolated static func label(_ contributions: [MuscleContribution]) -> String {
        func names(primary: Bool) -> String {
            contributions.filter { $0.isPrimary == primary }.map { MuscleNameSl.of($0.group).lowercased() }
                .joined(separator: ", ")
        }
        let target = names(primary: true), secondary = names(primary: false)
        if target.isEmpty { return "Dela \(secondary)" }
        return secondary.isEmpty ? "Dela \(target)" : "Dela \(target); pomagajo tudi \(secondary)"
    }
}
