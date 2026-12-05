import Charts
import GymCore
import GymData
import SwiftUI

/// A saved workout before it is started (Motra): about how long it takes, the muscles it works on the body figures,
/// the equipment, its volume over the workouts done from it, every exercise with its sets as they would start now,
/// and Začni and Samodejna progresija. Uredi opens the editor.
struct RoutineDetailView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var routine: Routine
    @State private var planned: Workout?
    @State private var volumes: [VolumePoint] = []
    @State private var editing = false
    @State private var error: String?
    @State private var detail: ExerciseDetailLink?

    struct VolumePoint: Identifiable {
        let date: Date
        let kg: Double
        var id: Date { date }
    }

    init(routine: Routine) {
        _routine = State(initialValue: routine)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DisplayTitle(text: routine.name, size: 34)
                Text(statsLine)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityIdentifier("routine.stats")
                muscleCard
                equipmentCard
                volumeCard
                SectionLabel(text: "Vaje")
                ForEach(planned?.entries ?? []) { entry in exerciseCard(entry) }
                if let error { Text(error).foregroundStyle(Theme.destructive) }
            }
            .padding(Theme.gutter)
            .padding(.bottom, 16)
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom) { actions }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Uredi") { editing = true }.accessibilityIdentifier("routine.edit")
            }
        }
        .sheet(isPresented: $editing, onDismiss: reload) { RoutineEditView(routine: routine) }
        .exerciseDetailSheet($detail)
        .task(id: env.planRevision) { reload() }
    }

    // MARK: Summary

    private var setCount: Int { routine.exercises.reduce(0) { $0 + $1.sets } }

    /// "~45 min · 6 vaj · 18 serij".
    private var statsLine: String {
        let minutes = RoutineSummary.estimatedMinutes(routine) { item in
            env.workingRest(exerciseId: item.exerciseId, defaultSec: env.profile.restSec)
        }
        return "~\(minutes) min \u{00B7} \(Self.count(routine.exercises.count, "vaja", "vaji", "vaje", "vaj")) "
            + "\u{00B7} \(Self.count(setCount, "serija", "seriji", "serije", "serij"))"
    }

    /// Slovenian count forms: 1 vaja, 2 vaji, 3–4 vaje, 5+ vaj (by the last two digits).
    static func count(_ n: Int, _ one: String, _ two: String, _ few: String, _ many: String) -> String {
        let form = switch n % 100 {
        case 1: one
        case 2: two
        case 3, 4: few
        default: many
        }
        return "\(n) \(form)"
    }

    @ViewBuilder
    private var muscleCard: some View {
        let muscles = RoutineSummary.muscles(routine) { env.library.exercise($0) }
        if !muscles.primary.isEmpty || !muscles.secondary.isEmpty {
            VStack(spacing: 10) {
                HStack(spacing: 16) {
                    ForEach([BodySide.front, .back], id: \.self) { side in
                        BodyMapView(side: side) { group in
                            if muscles.primary.contains(group) { return MuscleRole.target.color }
                            return muscles.secondary.contains(group) ? MuscleRole.secondary.color : MuscleRole.none.color
                        }
                    }
                }
                .frame(height: 200)
                Text(muscleNames(muscles.primary))
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Mišice: \(muscleNames(muscles.primary))")
            .accessibilityIdentifier("routine.muscles")
        }
    }

    private func muscleNames(_ groups: Set<MuscleGroup>) -> String {
        MuscleGroup.allCases.filter(groups.contains).map(\.displayName).joined(separator: ", ")
    }

    @ViewBuilder
    private var equipmentCard: some View {
        let equipment = RoutineSummary.equipment(routine) { env.library.exercise($0) }
        if !equipment.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Oprema")
                FlowLayout {
                    ForEach(equipment, id: \.self) { name in
                        Text(DisplayName.of(name))
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Theme.cardInner, in: .capsule)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("routine.equipment")
        }
    }

    @ViewBuilder
    private var volumeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Volumen")
            if volumes.count < 2 {
                Text(volumes.isEmpty ? "Še noben trening s to rutino." : "Graf se pokaže po drugem treningu.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Chart(volumes) { point in
                    LineMark(x: .value("Datum", point.date), y: .value("kg", point.kg))
                        .foregroundStyle(Theme.accent)
                    PointMark(x: .value("Datum", point.date), y: .value("kg", point.kg))
                        .foregroundStyle(Theme.accent)
                }
                .chartYAxisLabel("kg")
                .frame(height: 160)
            }
        }
        .padding(14)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("routine.volume")
    }

    // MARK: Exercises

    private func exerciseCard(_ entry: WorkoutEntry) -> some View {
        let exercise = env.library.exercise(entry.exerciseId)
        let mode = SetFieldFormat.mode(exercise: exercise, sets: entry.sets)
        let ordinals = SetOrdinal.ordinals(for: entry.sets)
        return VStack(alignment: .leading, spacing: 8) {
            // A tap on the exercise opens its page with the muscles it works.
            Button { detail = ExerciseDetailLink(id: entry.exerciseId) } label: {
                HStack(spacing: 12) {
                    ExerciseThumbnail(exercise: exercise, size: 44, showsMuscles: false)
                        .clipShape(.rect(cornerRadius: 12))
                    Text(DisplayName.of(exercise?.name ?? entry.exerciseId))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textTertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("routine.exercise.open.\(entry.exerciseId)")
            HStack {
                Text("Serija").frame(width: 52, alignment: .leading)
                ForEach(SetFieldFormat.fields(for: mode, setId: UUID()), id: \.self) { field in
                    Text(SetFieldFormat.shortLabel(field, unit: env.profile.unit)).frame(maxWidth: .infinity)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.textSecondary)
            ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, set in
                HStack {
                    Text(ordinals[index].badge)
                        .font(Theme.number(15, heavy: true))
                        .foregroundStyle(SetTimelineRow.badgeText(isActive: false, warmup: set.kind != .working))
                        .frame(width: 52, alignment: .leading)
                    ForEach(SetFieldFormat.fields(for: mode, setId: set.id), id: \.self) { field in
                        Text(SetFieldFormat.display(field, set: set, unit: env.profile.unit))
                            .font(Theme.number(17))
                            .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
        .accessibilityIdentifier("routine.exercise.\(entry.exerciseId)")
    }

    // MARK: Actions

    private var progressionOn: Bool { routine.policy != .off }

    private var actions: some View {
        VStack(spacing: 8) {
            Button(action: toggleProgression) {
                HStack {
                    Image(systemName: progressionOn ? "chart.line.uptrend.xyaxis" : "pause.circle")
                    Text("Samodejna progresija")
                    Spacer()
                    Text(progressionOn ? "Vklop" : "Izklop")
                        .foregroundStyle(progressionOn ? Theme.success : Theme.textSecondary)
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 18)
                .frame(minHeight: 50)
                .glassCapsule()
            }
            .buttonStyle(.plain)
            .accessibilityValue(progressionOn ? "Vklopljena" : "Izklopljena")
            .accessibilityIdentifier("routine.progression")
            if env.session == nil {
                PrimaryGlassButton(title: "Začni", identifier: "routine.start", action: start)
            } else {
                SecondaryGlassButton(title: "Trening že poteka", identifier: "routine.resume", minHeight: 56) {
                    NotificationCenter.default.post(name: .resumeWorkoutRequested, object: nil)
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 8)
    }

    /// On: the routine's progression (the app's default, double progression when that is off too); off: none.
    private func toggleProgression() {
        let fallback = ProgressionDefaultPreference.policy(env.defaults)
        let policy: ProgressionPolicy = progressionOn ? .off : (fallback == .off ? .double : fallback)
        let changed = Routine(id: routine.id, name: routine.name, emoji: routine.emoji, policy: policy,
                              paused: routine.paused, exercises: routine.exercises)
        do {
            try env.routines.upsert(changed)
            routine = changed
            env.planChanged()
        } catch {
            self.error = "Nastavitve ni bilo mogoče shraniti."
        }
    }

    private func start() {
        env.startSession(routine: routine)
        guard env.session != nil else { return }
        NotificationCenter.default.post(name: .resumeWorkoutRequested, object: nil)
    }

    private func reload() {
        if let fresh = try? env.routines.all().first(where: { $0.id == routine.id }) { routine = fresh }
        planned = env.plannedWorkout(routine)
        let recent = (try? env.workouts.recent(limit: 300)) ?? []
        volumes = RoutineSummary.volumes(recent, routineId: routine.id).map { VolumePoint(date: $0.date, kg: $0.kg) }
    }
}
