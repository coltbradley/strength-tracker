// The Trends tab, and the training week opened from the top of Program (native
// frames, decisions 3 and 4). The screens and their words are the Mac app's;
// here is only the way in. Read-only, and nothing here is needed to log a set.

import CoreBridge
import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI

struct TrendsTab: View {
    enum Page: Hashable, Identifiable {
        case lift(OpenLift), strength, load, running, fitness, body, season, review, year, bothSides, race(String)
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.tabIsShown) private var tabIsShown
    @AppStorage("body-span") private var bodySpan = BodySpan.today
    @State private var page: Page?
    /// Asked for by a widget, on a stack of its own.
    @State private var arriving: Page?
    @State private var stack = 0

    /// The made-up season has its own today, or its planned days are all past.
    static var now: Date {
        #if DEBUG
        if AppModel.isFixture { return FixtureReads.now }
        #endif
        return Date()
    }

    var body: some View {
        RunReadsView { reads, zone, reload in
            let day = AccountDay(Self.now, zone)
            let unit = model.settings.unit
            TrainingTrendsScreen(reads: reads, timeZone: zone, unit: unit, today: day.today, reload: reload,
                                 openLift: { page = .lift(OpenLift(id: $0, name: $1)) }, openStrength: { page = .strength },
                                 openLoad: { page = .load }, openRunning: { page = .running }, openFitness: { page = .fitness }, openBody: { page = .body },
                                 openSeason: { page = .season }, openReview: { page = .review }, openYear: { page = .year },
                                 openBothSides: { page = .bothSides })
                .paperBar()
                .navigationDestination(item: $page) { page in
                    Group {
                        switch page {
                        case .lift(let lift): LiftView(exerciseId: lift.id, name: lift.name)
                        case .strength: StrengthPlace(reads: reads, zone: zone, unit: unit, today: day.today, reload: reload)
                        case .load: TrainingLoadScreen(reads: reads, timeZone: zone, today: day.today, reload: reload)
                        case .running: RunningPage(reads: reads, zone: zone, today: day.today, reload: reload)
                        case .fitness: FitnessPlace(reads: reads, zone: zone, today: day.today, reload: reload)
                        case .body: BodyPlace(reads: reads, zone: zone, unit: unit, today: day.today, reload: reload)
                        case .season:
                            SeasonScreen(reads: reads, timeZone: zone, unit: unit, today: day.today,
                                         calendarFrom: day.adding(-14), calendarTo: day.adding(28), reload: reload)
                        case .review: WeekReviewPlace(reads: reads, zone: zone, reload: reload)
                        case .year: YearView()
                        case .race(let id):
                            if let desk = reads as? any RaceDesk { RaceScreen(reads: desk, id: id, timeZone: zone, today: day.today, reload: reload) }
                        case .bothSides: BothSidesScreen(reads: reads, timeZone: zone, today: day.today, reload: reload)
                        }
                    }
                    .openedPage()
                }
                .onChange(of: arriving, initial: true) { _, place in
                    guard let place else { return }
                    page = place
                    arriving = nil
                }
        }
        .id(stack)
        .onChange(of: tabIsShown ? Asks.shared.place : nil, initial: true) { _, place in
            switch place {
            case .race(let id)?: arriving = .race(id)
            case .races?: arriving = .season // Its first card is the races, with "Add a race".
            case .body?:
                bodySpan = .today
                arriving = .body
            default: return
            }
            page = nil
            stack += 1
            Asks.shared.place = nil
        }
        // A race's page, under Season, has its run's map.
        .routeMaps()
    }
}

struct OpenLift: Hashable, Identifiable {
    let id: String
    let name: String
}

/// These open a page of their own, so each holds what it opened: a second
/// one set on the tab would replace the first instead of going on top.
private struct AllLiftsPage: View {
    let reads: RunReads.Source
    let zone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    @State private var lift: OpenLift?

    var body: some View {
        TrendsScreen(reads: reads, timeZone: zone, unit: unit, today: today, weeks: 26, reload: reload,
                     openLift: { lift = OpenLift(id: $0, name: $1) })
            .navigationDestination(item: $lift) { LiftView(exerciseId: $0.id, name: $0.name).openedPage() }
    }
}

private struct StrengthPlace: View {
    private enum Page: Hashable, Identifiable {
        case lift(OpenLift), lifts, block(BlockRow)
        var id: Self { self }
    }

    let reads: RunReads.Source
    let zone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    @State private var page: Page?

    var body: some View {
        StrengthScreen(reads: reads, timeZone: zone, unit: unit, today: today, reload: reload,
                       openLift: { page = .lift(OpenLift(id: $0, name: $1)) }, openLifts: { page = .lifts }, openBlock: { page = .block($0) })
            .navigationDestination(item: $page) { page in
                Group {
                    switch page {
                    case .lift(let lift): LiftView(exerciseId: lift.id, name: lift.name)
                    case .lifts: AllLiftsPage(reads: reads, zone: zone, unit: unit, today: today, reload: reload)
                    case .block(let block): BlockPlace(block: block, reads: reads, zone: zone, unit: unit, today: today, reload: reload)
                    }
                }
                .openedPage()
            }
    }
}

private struct BlockPlace: View {
    let block: BlockRow
    let reads: RunReads.Source
    let zone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    @State private var lift: OpenLift?

    var body: some View {
        BlockReportScreen(reads: reads, name: block.name, choice: block.choice, timeZone: zone, unit: unit, today: today, reload: reload,
                          openLift: { lift = OpenLift(id: $0, name: $1) })
            .navigationDestination(item: $lift) { LiftView(exerciseId: $0.id, name: $0.name).openedPage() }
    }
}

private struct WeekReviewPlace: View {
    let reads: RunReads.Source
    let zone: TimeZone
    let reload: Int
    @Environment(AppModel.self) private var model
    @State private var lift: OpenLift?

    var body: some View {
        WeekReviewScreen(reads: reads, timeZone: zone, unit: model.settings.unit, today: AccountDay(TrendsTab.now, zone).today,
                         hasUnsent: model.counts.pending + model.counts.dead + model.counts.held > 0, reload: reload,
                         openLift: { lift = OpenLift(id: $0, name: $1) })
            .navigationDestination(item: $lift) { LiftView(exerciseId: $0.id, name: $0.name).openedPage() }
    }
}

/// Fitness, and what it leads to: your climbs, a run, the zones.
private struct FitnessPlace: View {
    let reads: RunReads.Source
    let zone: TimeZone
    let today: String
    let reload: Int
    @State private var zones = false
    @State private var climbs = false
    @State private var run: String?

    var body: some View {
        FitnessScreen(reads: reads, timeZone: zone, today: today, reload: reload, openRun: { run = $0 }, openClimbs: { climbs = true }, openZones: { zones = true })
            .navigationDestination(isPresented: $zones) { RunningZonesScreen(reads: reads, timeZone: zone, reload: reload).openedPage() }
            .navigationDestination(isPresented: $climbs) { ClimbsPlace(reads: reads, zone: zone, today: today, reload: reload).openedPage() }
            .navigationDestination(item: $run) { ActivityScreen(reads: reads, id: $0, timeZone: zone, reload: reload).openedPage() }
    }
}

struct ClimbsPlace: View {
    let reads: RunReads.Source
    let zone: TimeZone
    let today: String
    let reload: Int
    @State private var run: String?

    var body: some View {
        ClimbsScreen(reads: reads, timeZone: zone, today: today, reload: reload, openRun: { run = $0 })
            .navigationDestination(item: $run) { ActivityScreen(reads: reads, id: $0, timeZone: zone, reload: reload).openedPage() }
    }
}

private struct BodyPlace: View {
    let reads: RunReads.Source
    let zone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    @State private var injuries = false

    var body: some View {
        WellnessScreen(reads: reads, timeZone: zone, unit: unit, now: TrendsTab.now, reload: reload, openInjuries: { injuries = true })
            .navigationDestination(isPresented: $injuries) { InjuryTimelineScreen(reads: reads, timeZone: zone, today: today, reload: reload).openedPage() }
    }
}

private struct RunningPage: View {
    let reads: RunReads.Source
    let zone: TimeZone
    let today: String
    let reload: Int
    @State private var zones = false

    var body: some View {
        RunningTrendsScreen(reads: reads, timeZone: zone, today: today, reload: reload, openZones: { zones = true })
            .navigationDestination(isPresented: $zones) { RunningZonesScreen(reads: reads, timeZone: zone, reload: reload).openedPage() }
    }
}

extension View {
    fileprivate func paperBar() -> some View {
        toolbarBackground(Theme.paper, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar)
    }

    func openedPage() -> some View { background(Theme.paper).pageTitle(opened: true).paperBar() }
}

/// Program's way into the whole week, lifting and running together.
struct TrainingWeekRow: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    Text("Your training week").font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                    Text("Lifting and running, day by day, with totals").font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("open-training-week")
    }
}

struct TrainingWeekSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    var body: some View {
        RunReadsView(isSheet: true) { reads, zone, reload in
            WeekScreen(reads: reads, timeZone: zone, unit: model.settings.unit, reload: reload)
                .racePages(reads, zone, today: AccountDay(TrendsTab.now, zone).today)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .background(Theme.paper)
        .routeMaps()
    }
}

/// The week that ends, from Today.
struct WeekReviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        RunReadsView(isSheet: true) { reads, zone, reload in
            WeekReviewPlace(reads: reads, zone: zone, reload: reload)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .background(Theme.paper)
        .environment(\.screenColors, ScreenColors(page: Theme.paper, card: Theme.card))
    }
}

/// Today's one quiet line about the week, on Sunday evening and Monday. Put
/// away, it stays away for that week, on this phone.
struct WeekReviewRow: View {
    /// The account's zone; without it the week is not known, and nothing is said.
    let zone: TimeZone?
    @Environment(AppModel.self) private var model
    @AppStorage("week-review-dismissed") private var dismissed = ""
    @State private var isOpen = false

    private static let mark = "week"

    var body: some View {
        if let zone, let owner = model.account?.ownerId, let monday = WeekReview.offered(Date(), zone),
           !TodayIgnored.ids(dismissed, owner: owner, day: monday).contains(Self.mark) {
            HStack(spacing: Tokens.s4) {
                Button { isOpen = true } label: {
                    HStack(spacing: Tokens.s4) {
                        Text("Your week, \(WeekReview.range(monday))").font(Words.plainStrong).foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                        Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("week-review-line")
                Button { dismissed = TodayIgnored.adding(Self.mark, to: dismissed, owner: owner, day: monday) } label: {
                    Image(systemName: "xmark").foregroundStyle(Theme.textDim)
                        .frame(width: Theme.minTarget, height: Theme.minTarget).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Put away for this week")
                .accessibilityIdentifier("week-review-dismiss")
            }
            .sheet(isPresented: $isOpen) { WeekReviewSheet() }
        }
    }
}
