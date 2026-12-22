// The Mac app: analysis and planning, read-only for now. A native macOS
// SwiftUI target (no Catalyst) over the shared StrengthUI package.
//
// It runs on `FixtureReads` (made-up data, labelled in the window) until
// sign-in is shared between the apps: the iPhone v0 owns sign-in through
// supabase-swift, and `PostgRESTAnalysisReads` only needs its access token
// (native/README.md, "StrengthUI and the Mac app"). Garmin delivery is the
// `WorkoutDelivery` seam with its not-built placeholder.

import GarminDelivery
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI

@main
struct StrengthMacApp: App {
    /// Crash and error reporting (ST-159): Sentry when the build carries a
    /// DSN, nothing otherwise. Failed reads will report through it once the
    /// Mac reads the server (ST-165: `PostgRESTAnalysisReads(reporter:)`).
    let reporter = CrashReporting.start(dsn: Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String)

    var body: some Scene {
        WindowGroup("Strength") {
            MacRootView(reads: FixtureReads(), usingFixtures: true, delivery: NotBuiltDelivery())
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Refresh") { NotificationCenter.default.post(name: .strengthRefresh, object: nil) }
                    .keyboardShortcut("r")
            }
        }
        Settings {
            MacSettingsView()
        }
    }
}

extension Notification.Name {
    static let strengthRefresh = Notification.Name("productions.graphite.strength.refresh")
}

enum Pane: String, CaseIterable, Identifiable {
    case today, week, history, endurance, body, trends, season, garmin
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: "Today"
        case .week: "Week"
        case .history: "History"
        case .endurance: "Endurance"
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
        case .history: "list.bullet.rectangle"
        case .endurance: "figure.run"
        case .body: "bed.double"
        case .trends: "chart.xyaxis.line"
        case .season: "calendar"
        case .garmin: "applewatch"
        }
    }
}

struct MacRootView: View {
    let reads: any AnalysisReads & EnduranceReads & TrainingWeekReads
    let usingFixtures: Bool
    let delivery: any WorkoutDelivery

    @State private var pane: Pane? = .today
    @State private var reload = 0
    /// Device-local display preference (AGENTS.md, Settings): never synced.
    @AppStorage("loadUnit") private var unitRaw = LoadUnit.kg.rawValue

    /// The user's zone should come from their profile (`app_tz`); until the
    /// Mac reads it, the Mac's own zone stands in.
    private var timeZone: TimeZone { .current }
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
                    Text("Sample data: sign-in is not wired into the Mac app yet.")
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
        let today = Dates.localDate(now, timeZone)
        switch pane ?? .today {
        case .today:
            TodayScreen(reads: reads, unit: unit, timeZone: timeZone, reload: reload)
        case .week:
            WeekScreen(reads: reads, timeZone: timeZone, reload: reload)
        case .history:
            HistoryScreen(reads: reads, timeZone: timeZone, reload: reload)
        case .endurance:
            EnduranceScreen(reads: reads, timeZone: timeZone, reload: reload)
        case .body:
            // Twenty-eight days ending today; a day early on the instant, so
            // no zone's first day is cut.
            WellnessScreen(reads: reads, timeZone: timeZone, unit: unit, today: today,
                           since: Dates.localDate(now.addingTimeInterval(-27 * 86_400), timeZone),
                           weighedSince: Self.iso(now.addingTimeInterval(-29 * 86_400)), reload: reload)
        case .trends:
            TrendsScreen(reads: reads, timeZone: timeZone, unit: unit,
                         since: Self.iso(now.addingTimeInterval(-26 * 7 * 86_400)), reload: reload)
        case .season:
            SeasonScreen(reads: reads, timeZone: timeZone, today: today,
                         calendarFrom: Dates.localDate(now.addingTimeInterval(-14 * 86_400), timeZone),
                         calendarTo: Dates.localDate(now.addingTimeInterval(28 * 86_400), timeZone),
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
