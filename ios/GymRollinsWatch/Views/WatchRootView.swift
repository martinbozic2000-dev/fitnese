import GymWatchLink
import SwiftUI

/// The running phone workout, or the home screen (this week, Začni trening).
struct WatchRootView: View {
    @Environment(WatchAppModel.self) private var app
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let workout = app.workout.workout {
                    WorkoutPagesView(workout: workout)
                } else {
                    HomeView()
                }
            }
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .start: StartView()
                case .routines: RoutinesView()
                }
            }
        }
        // A workout started (from here or the phone) or ended: back to the root, which shows it.
        .onChange(of: app.workout.workout?.id) { _, _ in path = NavigationPath() }
        .task { await app.recorder.prepare() }
    }
}

enum WatchRoute: Hashable {
    case start, routines
}

/// Workouts this week and Začni trening.
struct HomeView: View {
    @Environment(WatchAppModel.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let count = app.workout.state?.weekWorkouts {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(count)")
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .foregroundStyle(WatchTheme.accent)
                        Text(Self.weekLabel(count)).font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                    .accessibilityElement(children: .combine)
                }
                NavigationLink(value: WatchRoute.start) {
                    Text("Začni trening").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(WatchTheme.accent)
                if let notice = app.workout.notice {
                    Text(notice).font(.footnote).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Fitnese")
    }

    /// "1 trening / 2 treninga / 3 treningi / 5 treningov ta teden".
    static func weekLabel(_ count: Int) -> String {
        let word: String
        switch count % 100 {
        case 1: word = "trening"
        case 2: word = "treninga"
        case 3, 4: word = "treningi"
        default: word = "treningov"
        }
        return "\(word) ta teden"
    }
}

/// Današnji trening or one of the routines (Predloge).
struct StartView: View {
    @Environment(WatchAppModel.self) private var app

    var body: some View {
        List {
            if let today = app.workout.state?.today {
                Button {
                    app.workout.startToday()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Današnji trening").font(.headline)
                        Text(today.title).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .disabled(!today.canStart)
            }
            NavigationLink(value: WatchRoute.routines) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Predloge").font(.headline)
                    Text("Moje rutine").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let notice = app.workout.notice {
                Text(notice).font(.footnote).foregroundStyle(.orange)
            }
        }
        .navigationTitle("Začni")
    }
}

/// The owner's routines; a tap starts one on the phone.
struct RoutinesView: View {
    @Environment(WatchAppModel.self) private var app

    var body: some View {
        List {
            let routines = app.workout.state?.routines ?? []
            if routines.isEmpty {
                Text("Ni rutin. Sestavi jih na iPhonu.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(routines) { routine in
                Button {
                    app.workout.start(routineId: routine.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(routine.name).font(.headline).lineLimit(2)
                        Text(Self.exercisesLabel(routine.exerciseCount)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if let notice = app.workout.notice {
                Text(notice).font(.footnote).foregroundStyle(.orange)
            }
        }
        .navigationTitle("Predloge")
    }

    /// "1 vaja / 2 vaji / 3 vaje / 5 vaj".
    static func exercisesLabel(_ count: Int) -> String {
        switch count % 100 {
        case 1: "\(count) vaja"
        case 2: "\(count) vaji"
        case 3, 4: "\(count) vaje"
        default: "\(count) vaj"
        }
    }
}

enum WatchTheme {
    /// Fitnese's coral (the phone's `Theme.accent`).
    static let accent = Color(red: 1.0, green: 0.42, blue: 0.447)
    static let success = Color(red: 0.31, green: 0.82, blue: 0.65)
    /// The green of "Potrdi serijo" (dark text on it).
    static let confirm = Color(red: 0.40, green: 0.84, blue: 0.36)
    static let warmup = Color(red: 0.96, green: 0.72, blue: 0.35)
    /// A solid fill behind a white symbol (the phone's `Theme.primaryFill`).
    static let primaryFill = Color(red: 0.76, green: 0.18, blue: 0.23)
    /// Heart rate (the phone's `Theme.Metric.heartRate`).
    static let heartRate = Color(red: 1.0, green: 0.41, blue: 0.38)
}
