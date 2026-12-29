// The account's endurance and analysis reads (ST-179), and the pages made of
// them alone. The Record tab lists them beside the workouts (RecordView.swift);
// Body is under Trends (`WellnessScreen`).
//
// These reads keep what they fetched (routes, heart rate, sleep) in one folder
// that belongs to one account: another account's sign-in empties it, and so
// does signing out. Nothing here is needed to log a set.

import CoreBridge
import ErrorReports
import StrengthPresentation
import StrengthReads
import StrengthSync
import StrengthUI
import Supabase
import SwiftUI

enum RunReads {
    typealias Source = any EnduranceReads & AccountReads & AnalysisReads & TrainingWeekReads & TrainingTrendsReads & RunningZonesReads & RunningZonesWrites & RunningPlanReads & RunningPlanWrites & PlannedRunReads & RouteMapReads & CheckinReads & AdaptationReads & ProgramMonthReads & BothSidesReads & StrengthPageReads & FuelReads & NameReads & FitnessReads & InjuryTimelineReads & ConditionsReads

    static let folder = AppModel.dataDirectory.appendingPathComponent("run-reads", isDirectory: true)
    static let cache = AccountCache(directory: folder)

    /// Opening the folder again ends every reader opened before it, so every
    /// screen shares the one that is open for the signed-in account.
    @MainActor private static var opened: (owner: String, source: Source)?

    /// The signed-in account's reads (the demo's in fixture mode), or nil.
    @MainActor static func source(for model: AppModel) -> Source? {
        #if DEBUG
        if AppModel.isFixture { return FixtureReads(skiDay: AppModel.today()) }
        #endif
        guard let owner = model.account?.ownerId, let config = model.config, let client = model.client else { return nil }
        if let opened, opened.owner == owner { return opened.source }
        guard let source = open(owner: owner, config: config, auth: client.auth, reporter: model.reporter) else { return nil }
        opened = (owner, source)
        return source
    }

    /// Sign-out: everything saved goes, and the next sign-in opens its own.
    @MainActor static func forget() throws {
        opened = nil
        MapTools.forget()
        FilmExporter.shared.clear()
        // All are tried, whichever fails.
        let maps = Result { try MapAreas.shared.forget() }, pictures = Result { try SkiPictures.shared.forget() }
        try cache.clear()
        try maps.get()
        try pictures.get()
    }

    /// The reads for `owner`, or nil when this phone has nowhere private to keep them.
    private static func open(owner: String, config: SupabaseConfig, auth: AuthClient, reporter: ErrorReporter) -> Source? {
        do {
            return PostgRESTAnalysisReads(
                config: PostgRESTConfig(url: config.url, anonKey: config.anonKey),
                accessToken: { try await token(for: owner, auth) },
                cache: try cache.open(owner: owner), reporter: reporter)
        } catch {
            return nil
        }
    }

    /// Only `owner`'s token: a read must never run as whoever signed in next.
    static func token(for owner: String, _ auth: AuthClient) async throws -> String {
        let session: Session
        do {
            session = try await auth.session
        } catch is URLError {
            throw TokenUnavailable.noAnswer
        } catch AuthError.sessionMissing {
            throw TokenUnavailable.signedOut
        } catch {
            throw TokenUnavailable.refused("The sign-in could not be renewed.")
        }
        guard session.user.id.uuidString.lowercased() == owner else { throw TokenUnavailable.signedOut }
        return session.accessToken
    }
}

struct RecordTab: View {
    var body: some View { RecordView().routeMaps() }
}

/// Opens the account's reads and asks for its time zone before showing a day.
/// The phone's own zone is never used in its place (docs/rules/offline.md).
struct RunReadsView<Content: View>: View {
    /// In a sheet, whose name belongs in the bar.
    var isSheet = false
    @ViewBuilder let content: (RunReads.Source, TimeZone, Int) -> Content

    @Environment(AppModel.self) private var model
    @Environment(\.tabIsShown) private var tabIsShown
    @State private var reads: RunReads.Source?
    @State private var zone: TimeZone?
    /// `zone` is this visit's answer, not only the saved copy of one.
    @State private var isZoneRead = false
    @State private var asked = false
    @State private var reload = 0
    @State private var lastRead = LastRead()

    var body: some View {
        NavigationStack {
            Group {
                if let reads, let zone {
                    content(reads, zone, reload)
                } else if asked {
                    ContentUnavailableView {
                        Label("Nothing to show yet", systemImage: "icloud.slash")
                    } description: {
                        Text("This needs a connection the first time. Your workouts do not.")
                    } actions: {
                        Button("Try again") { readAgain() }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            // A stack does not hide its own page with it.
            .accessibilityHidden(!tabIsShown)
            .pageTitle(opened: isSheet)
            .refreshable { readAgain() }
        }
        // Another day, or the app coming back on one: read again.
        .onChange(of: model.localDate) { readAgain() }
        .onChange(of: tabIsShown) { _, isShown in if isShown, !lastRead.holds(model.readKey) { readAgain() } }
        .task(id: reload) {
            if reads == nil {
                reads = RunReads.source(for: model)
                lastRead.keep(model.readKey)
            }
            guard !isZoneRead else { return }
            let source = reads
            // The account's calendar as last read, so that the page need not wait for it.
            if zone == nil {
                let saved = AccountDay.zone(await SavedCopy.of { await source?.accountTimeZone() })
                guard !Task.isCancelled else { return }
                zone = saved
            }
            let answer = AccountDay.zone(await source?.accountTimeZone())
            guard !Task.isCancelled else { return }
            asked = true
            guard let answer else { return }
            isZoneRead = true
            let before = zone
            zone = answer
            // Drawn on another calendar: everything is read again on the right one.
            if let before, before != answer { readAgain() }
        }
    }

    private func readAgain() {
        lastRead.keep(model.readKey)
        reload += 1
    }
}
