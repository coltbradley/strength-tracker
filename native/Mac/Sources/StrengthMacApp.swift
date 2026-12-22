// The Mac app: analysis and planning, read-only for now. A native macOS
// SwiftUI target (no Catalyst) over the shared StrengthUI package.
//
// It shows the signed-in account's record (`MacAccount`), and the sign-in
// screen when there is none. Sample data needs a debug build launched with
// -sample-data. Garmin delivery is the `WorkoutDelivery` seam with its
// not-built placeholder.

import GarminDelivery
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI

@main
struct StrengthMacApp: App {
    @State private var account: MacAccount

    init() {
        // Crash and error reporting (ST-159): Sentry when the build carries a
        // DSN, nothing otherwise. Refused reads report through it.
        let reporter = CrashReporting.start(dsn: Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String)
        _account = State(initialValue: MacAccount(reporter: reporter))
    }

    var body: some Scene {
        WindowGroup("Strength") {
            MacWindow(account: account, delivery: NotBuiltDelivery())
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Refresh") { NotificationCenter.default.post(name: .strengthRefresh, object: nil) }
                    .keyboardShortcut("r")
            }
        }
        Settings {
            VStack(alignment: .leading, spacing: 0) {
                MacSettingsView()
                MacAccountSettings(account: account)
            }
        }
    }
}

extension Notification.Name {
    static let strengthRefresh = Notification.Name("productions.graphite.strength.refresh")
}

enum Pane: String, CaseIterable, Identifiable {
    case today, week, training, history, endurance, zones, body, trends, season, garmin
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: "Today"
        case .week: "Week"
        case .training: "Trends"
        case .history: "History"
        case .endurance: "Endurance"
        case .zones: "Zones"
        case .body: "Body"
        case .trends: "Lift trends"
        case .season: "Season"
        case .garmin: "Garmin"
        }
    }
    var symbol: String {
        switch self {
        case .today: "sun.max"
        case .week: "calendar.day.timeline.left"
        case .training: "chart.bar.xaxis"
        case .history: "list.bullet.rectangle"
        case .endurance: "figure.run"
        case .zones: "heart.text.square"
        case .body: "bed.double"
        case .trends: "chart.xyaxis.line"
        case .season: "calendar"
        case .garmin: "applewatch"
        }
    }
}

struct MacRootView: View {
    let reads: any AnalysisReads & EnduranceReads & TrainingWeekReads & TrainingTrendsReads & RunningZonesReads
    let usingFixtures: Bool
    let delivery: any WorkoutDelivery
    /// The account's zone (`app_tz`), never the Mac's: `AccountWindow`.
    let timeZone: TimeZone

    @State private var pane: Pane? = .today
    @State private var reload = 0
    /// Device-local display preference (AGENTS.md, Settings): never synced.
    @AppStorage("loadUnit") private var unitRaw = LoadUnit.kg.rawValue

    private var unit: LoadUnit { LoadUnit(rawValue: unitRaw) ?? .kg }

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { p in
                Label(p.title, systemImage: p.symbol).tag(p)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            VStack(spacing: 0) {
                if usingFixtures {
                    Text("Sample data. None of this is a real person’s training.")
                        .font(.callout)
                        .frame(maxWidth: .infinity)
                        .padding(6)
                        .background(.blue.opacity(0.12))
                }
                detail
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .strengthRefresh)) { _ in reload += 1 }
        .frame(minWidth: 900, minHeight: 560)
    }

    @ViewBuilder var detail: some View {
        let now = Date()
        let day = AccountDay(now, timeZone)
        let today = day.today
        switch pane ?? .today {
        case .today:
            TodayScreen(reads: reads, unit: unit, timeZone: timeZone, reload: reload)
        case .week:
            WeekScreen(reads: reads, timeZone: timeZone, reload: reload)
        case .training:
            TrainingTrendsScreen(reads: reads, timeZone: timeZone, unit: unit, today: today, reload: reload,
                                 openLifts: { pane = .trends }, openBody: { pane = .body })
        case .history:
            HistoryScreen(reads: reads, timeZone: timeZone, reload: reload)
        case .endurance:
            EnduranceScreen(reads: reads, timeZone: timeZone, reload: reload)
        case .zones:
            RunningZonesScreen(reads: reads, timeZone: timeZone, reload: reload)
        case .body:
            // Twenty-eight days ending today; a day early on the instant, so
            // no zone's first day is cut.
            WellnessScreen(reads: reads, timeZone: timeZone, unit: unit, today: today,
                           since: day.adding(-27),
                           weighedSince: Self.iso(now.addingTimeInterval(-29 * 86_400)), reload: reload)
        case .trends:
            TrendsScreen(reads: reads, timeZone: timeZone, unit: unit,
                         weeks: 26, reload: reload)
        case .season:
            SeasonScreen(reads: reads, timeZone: timeZone, unit: unit, today: today,
                         calendarFrom: day.adding(-14),
                         calendarTo: day.adding(28),
                         reload: reload)
        case .garmin:
            GarminScreen(delivery: delivery)
        }
    }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
}

struct MacSettingsView: View {
    @AppStorage("loadUnit") private var unitRaw = LoadUnit.kg.rawValue

    var body: some View {
        Form {
            Picker("Show loads in", selection: $unitRaw) {
                ForEach(LoadUnit.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
