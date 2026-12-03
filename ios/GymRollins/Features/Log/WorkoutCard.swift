import GymCore
import GymData
import SwiftUI

/// One workout in the Log: the date on the left (day number over the weekday), then the name, a stats line
/// ("1 h 13 min · 18 serij · 8.677 kg") and each exercise with its best set, at most `exerciseLimit` of them.
struct WorkoutCard: View {
    let workout: Workout
    let recordCount: Int
    let unit: WeightUnit
    /// Resolves each entry's name and mode (reps/time/cardio); a `nil` exercise falls back to the sets' shape.
    var library: ExerciseLibrary?

    /// Four exercises keep a card to a glance; the rest are "+N vaj".
    static let exerciseLimit = 4

    var body: some View {
        NavigationLink(value: workout.id) {
            HStack(alignment: .top, spacing: 14) {
                dateBadge
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(workout.name).font(.headline).foregroundStyle(Theme.textPrimary).lineLimit(1)
                        Spacer(minLength: 4)
                        if recordCount > 0 {
                            Label(WorkoutText.count(recordCount, "rekord", "rekorda", "rekordi", "rekordov"),
                                  systemImage: "trophy.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Theme.record)
                                .labelStyle(.titleAndIcon)
                        }
                    }
                    Text(WorkoutText.statsLine(workout, unit: unit))
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                    exerciseLines
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("log.workout.\(workout.id.uuidString)")
    }

    private var dateBadge: some View {
        VStack(spacing: 0) {
            Text(workout.startedAt.formatted(.dateTime.day()))
                .font(Theme.number(24, heavy: true)).foregroundStyle(Theme.textPrimary)
            Text(workout.startedAt.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(.caption2.weight(.bold)).foregroundStyle(Theme.accent)
        }
        .frame(width: 44)
        .padding(.vertical, 6)
        .background(Theme.cardInner, in: .rect(cornerRadius: 10))
    }

    @ViewBuilder
    private var exerciseLines: some View {
        let lines = exercises
        if !lines.items.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(lines.items.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(line.name).font(.subheadline).foregroundStyle(Theme.textPrimary).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(line.best).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                if lines.more > 0 {
                    Text("+ " + WorkoutText.count(lines.more, "vaja", "vaji", "vaje", "vaj"))
                        .font(.caption).foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.top, 2)
        }
    }

    /// The exercises with a working set, in order, at most `exerciseLimit`, and how many more.
    private var exercises: (items: [(name: String, best: String)], more: Int) {
        let done = workout.entries.filter { !WorkoutMetrics.workingSets($0).isEmpty }
        let items = done.prefix(Self.exerciseLimit).map { entry in
            let mode = SetFieldFormat.mode(exercise: library?.exercise(entry.exerciseId), sets: entry.sets)
            let name = library.map { WorkoutExerciseList.name(of: entry, library: $0) }
                ?? DisplayName.of(entry.exerciseId)
            return (name: name,
                    best: WorkoutText.bestSet(entry, unit: unit, mode: mode))
        }
        return (Array(items), max(0, done.count - Self.exerciseLimit))
    }
}
