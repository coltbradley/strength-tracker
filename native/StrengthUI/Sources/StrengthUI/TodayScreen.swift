// Today on the Mac: what the day holds and what is done of it, what needs
// noticing, and this week, on one page. Nothing is logged here. The iPhone has
// its own Train tab.

#if os(macOS)
import AppKit
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct TodayScreen: View {
    public typealias Reads = TrainingWeekReads & RunningPlanReads & TrainingTrendsReads
    let reads: any Reads
    let unit: LoadUnit
    let timeZone: TimeZone
    let reload: Int
    /// The sample's days are fixed.
    let now: @Sendable () -> Date
    let open: (DeskPage) -> Void

    @State private var dayChanges = 0

    public init(reads: any Reads, unit: LoadUnit, timeZone: TimeZone, reload: Int, now: @escaping @Sendable () -> Date, open: @escaping (DeskPage) -> Void) {
        self.reads = reads
        self.unit = unit
        self.timeZone = timeZone
        self.reload = reload
        self.now = now
        self.open = open
    }

    /// What one reading of the page holds.
    struct Day: Codable, Sendable {
        var week: TrainingWeek
        var plan: RunningPlanState?
        var planIsSaved: Bool
        /// As it may be judged by: a saved "clear" is not clear any more.
        var picture: TrainingPicture?
    }

    public var body: some View {
        let reads = reads, times = reload + dayChanges
        ReadView(reload: times, timeZone: timeZone, load: { await Self.read(reads) }) { day in
            // Left open overnight, the account's day moves on: read again.
            TimelineView(.everyMinute) { _ in
                TodayPage(model: model(day), notices: TodayNotices(reads: reads, timeZone: timeZone, reload: times, today: AccountDay(now(), timeZone).today, open: open), open: open)
                    .onChange(of: TodayModel.accountDay(day.week, now: now())) { dayChanges += 1 }
            }
        }
    }

    private static func read(_ reads: any Reads) async -> Cached<Day>? {
        async let week = reads.today()
        async let plan = reads.runningPlan(week: 0)
        guard let week = await week else { return nil }
        let answer = await plan
        return Cached(value: Day(week: week.value, plan: answer?.value, planIsSaved: answer?.stale != nil, picture: PlanToday.picture(week)),
                      fetchedAt: week.fetchedAt, stale: week.stale)
    }

    private func model(_ day: Day) -> TodayModel {
        let device = TodayModel.accountDay(day.week, now: now())
        let plan = day.plan.flatMap { PlanToday.build($0, day: PlanToday.day($0, saved: day.planIsSaved, device: device), picture: day.picture, asked: true) }
        return TodayModel.build(day.week, unit: unit, now: now(), plan: plan, planFailed: day.plan == nil)
    }
}

struct TodayPage: View {
    let model: TodayModel
    let notices: TodayNotices
    let open: (DeskPage) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                lead
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        day.frame(minWidth: 380, maxWidth: .infinity)
                        aside.frame(minWidth: 340, maxWidth: .infinity)
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        day
                        aside
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
            .textSelection(.enabled)
        }
    }

    private var lead: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.date).font(Words.note).foregroundStyle(Theme.textDim)
            if let old = model.outOfDate { Text(old).font(Words.plainStrong) }
            HStack(alignment: .firstTextBaseline) {
                if model.isSafety { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger).accessibilityLabel("Safety") }
                Text(model.verdict).font(Words.title).fixedSize(horizontal: false, vertical: true)
            }
            if let detail = model.verdictDetail { Text(detail).font(Words.plain).foregroundStyle(Theme.textDim) }
        }
    }

    private var day: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(model.sides) { side in
                TodaySideCard(side: side, plan: side.modality == .run ? model.plan : nil, open: open)
            }
        }
    }

    private var aside: some View {
        VStack(alignment: .leading, spacing: 16) {
            notices
            CardFrame(title: "This week") {
                WeekStrip(days: model.strip)
                ForEach(model.sides) { Text($0.counts).font(Words.plain).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
                FocusView(focus: model.focus)
            }
            CardFrame(title: "At a glance") {
                ForEach(model.glance) { GlanceLineView(line: $0) }
            }
        }
    }
}

struct TodaySideCard: View {
    let side: TodaySide
    let plan: PlanToday?
    let open: (DeskPage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(side.title).font(Words.smallStrong).foregroundStyle(side.modality == .lift ? Theme.accent : Theme.info).accessibilityAddTraits(.isHeader)
            if side.items.isEmpty, let empty = side.empty { Text(empty).font(side.leads ? Words.heading : Words.strong) }
            if let plan { TodayPlannedRun(plan: plan) }
            ForEach(side.items) { TodayItem(item: $0, prominent: side.leads, open: open) }
            if let note = side.note { NoteText(note) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .screenCard()
    }
}

/// A session to open, or a planned day with its lifts.
struct TodayItem: View {
    let item: TrainingItem
    let prominent: Bool
    let open: (DeskPage) -> Void

    var body: some View {
        if let page = item.page {
            Button { open(page) } label: {
                HStack {
                    TrainingItemView(item: item, prominent: prominent)
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.right").font(Words.small).foregroundStyle(Theme.textDim).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle())
        } else {
            TrainingItemView(item: planned, prominent: prominent)
            ForEach(item.lifts) { lift in
                Button { open(.lift(id: lift.id, name: lift.name)) } label: { Text(lift.name).font(Words.body) }
                    .buttonStyle(LinkButtonStyle())
                    .help("Open \(lift.name)")
            }
        }
    }

    /// The names are links under it instead.
    private var planned: TrainingItem {
        var out = item
        if !item.lifts.isEmpty { out.facts = nil }
        return out
    }
}

/// The run from the coach's plan, as the iPhone's Train tab words it.
struct TodayPlannedRun: View {
    let plan: PlanToday
    @State private var isCopied = false

    var body: some View {
        if let unknown = plan.holdUnknown { NoteText(unknown) }
        ForEach(plan.runs) { run in
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    ModalityMark(modality: .run, filled: false)
                    Text(run.title).font(Words.heading)
                }
                Text(plan.hold == nil ? "Planned" : "Planned, on hold").font(Words.plain)
                if let facts = run.facts { NoteText(facts) }
                ForEach(run.steps) { step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(step.name).font(Words.plainStrong).frame(width: 90, alignment: .leading)
                        Text(step.detail).font(Words.plain).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
                ForEach(Array(run.words.enumerated()), id: \.offset) { _, words in Text(words).font(Words.body) }
                NoteText(run.source)
            }
        }
        if let unread = plan.unread {
            Text(unread).font(Words.body)
            if let source = plan.source { NoteText(source) }
        }
        if let hold = plan.hold {
            Divider()
            Text("To send your coach").font(Words.plainStrong)
            Text("“\(hold.message)”").font(Words.body).fixedSize(horizontal: false, vertical: true)
            Button(isCopied ? "Copied" : "Copy message") {
                NSPasteboard.general.clearContents()
                isCopied = NSPasteboard.general.setString(hold.message, forType: .string)
            }
            .buttonStyle(LinkButtonStyle())
            NoteText(PlanHold.rule)
        }
    }
}

/// The notices of Trends; nothing at all when there is nothing to notice.
struct TodayNotices: View {
    let reads: any TrainingTrendsReads
    let timeZone: TimeZone
    let reload: Int
    let today: String
    let open: (DeskPage) -> Void
    @State private var model: NoticingModel?
    @State private var age: String?
    @State private var hasFailed = false

    var body: some View {
        Group {
            if let model {
                NoticingCard(model: model, age: age) { open(.lift(id: $0, name: $1)) }
            } else if hasFailed {
                CardFrame(title: TrendsBlock.noticing.title) { NoteText(TrendsText.failed) }
            } else {
                // A view that is always there, so that it can read.
                Color.clear.frame(height: 0)
            }
        }
        .task(id: "\(reload) \(today)") {
            let answer = await reads.noticing(TrendWindow.ending(today, weeks: 8))
            guard !Task.isCancelled else { return }
            hasFailed = answer == nil
            model = answer.flatMap { NoticingModel.build($0.value, timeZone: timeZone) }
            age = answer.flatMap { TrendsText.age($0.stale, $0.fetchedAt, timeZone) }
        }
    }
}

struct WeekStrip: View {
    let days: [StripDay]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(days) { day in
                VStack(spacing: 4) {
                    Text(day.letter).font(Words.smallStrong)
                    HStack(spacing: 3) {
                        ForEach(Array(day.marks.enumerated()), id: \.offset) { ModalityMark(modality: $1.modality, filled: $1.filled) }
                    }
                    .frame(height: 10)
                    Text(day.number).font(Words.small).monospacedDigit()
                }
                .frame(maxWidth: 64)
                .padding(.vertical, 6)
                .background(day.isToday ? AnyShapeStyle(Theme.key) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(day.spoken)
            }
        }
    }
}
#endif
