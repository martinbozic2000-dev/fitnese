import GymCore
import GymData
import SwiftUI

/// Today's calendar: pick today or a later day to see what it trains (that closes the sheet), or page back and pick a
/// past day to see the workouts done on it, right under the calendar (owner, 2026-12-03). Each day's dot says whether
/// a workout was done (green) or is planned (red), and the month's counts sit underneath (owner, 2026-11-19: see which
/// day is still empty and which is not).
struct TodayDatePickerSheet: View {
    let now: Date
    let days: TrainingCalendar
    let onPick: (TodayDay) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var env
    /// A day before today picked in the calendar: its workouts show under it.
    @State private var pastDay: Date?
    @State private var pastWorkouts: [Workout] = []
    private let selected: Date
    /// A day in the month shown: the stats row counts that month.
    @State private var month: Date

    init(selected: TodayDay, now: Date, days: TrainingCalendar, onPick: @escaping (TodayDay) -> Void) {
        self.now = now
        self.days = days
        self.onPick = onPick
        let date = selected.date(now: now)
        self.selected = date
        _month = State(initialValue: date)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    TrainingCalendarView(selected: selected, now: now, days: days,
                                         onPick: { picked($0) }, onMonth: { month = $0 })
                        .accessibilityIdentifier("today.datePicker")
                    MetricRow(readings: TrainingMonthText.readings(days.stats(forMonthOf: month)), size: .medium,
                              prefix: "today.calendar")
                        .padding(.horizontal, 8)
                    if let pastDay { pastDaySection(pastDay) }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 24)
            }
            .navigationDestination(for: UUID.self) { WorkoutDetailView(workoutId: $0) }
            .navigationTitle("Izberi dan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Today") { pick(.today) }.accessibilityIdentifier("today.datePicker.today")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.large]) // the calendar's rows are tall: the stats row only fits whole
    }

    private func pick(_ day: TodayDay) {
        onPick(day)
        dismiss()
    }

    /// Today or later: Today shows it. Earlier: the day's workouts show here.
    private func picked(_ date: Date) {
        let calendar = days.calendar
        guard calendar.startOfDay(for: date) < calendar.startOfDay(for: now) else {
            pick(TodayDay(date: date, now: now))
            return
        }
        pastDay = date
        pastWorkouts = Self.workouts(on: date, from: env, calendar: calendar)
    }

    /// The finished workouts that started on `date`'s day, earliest first.
    private static func workouts(on date: Date, from env: AppEnvironment, calendar: Calendar) -> [Workout] {
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let since = (try? env.workouts.finished(since: start)) ?? []
        return since.filter { $0.startedAt < end }.sorted { $0.startedAt < $1.startedAt }
    }

    private func pastDaySection(_ date: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                .font(.headline).foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if pastWorkouts.isEmpty {
                Text("Ta dan ni bilo treninga.").font(.subheadline).foregroundStyle(Theme.textSecondary)
                    .accessibilityIdentifier("today.calendar.pastDay.empty")
            } else {
                ForEach(pastWorkouts) { workout in
                    WorkoutCard(workout: workout, recordCount: 0, unit: env.profile.unit, library: env.library)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("today.calendar.pastDay")
    }
}
