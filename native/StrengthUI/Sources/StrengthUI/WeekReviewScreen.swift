// "Your week": what was done, what moved, how the body was and what comes, on
// one page. Read-only. Every word, number and order is decided in
// StrengthPresentation (WeekReview.swift); a section with nothing to say is not there.

#if canImport(SwiftUI)
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct WeekReviewScreen: View {
    let reads: any WeekReviewReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let hasUnsent: Bool
    let reload: Int
    let openLift: ((String, String) -> Void)?

    /// Weeks from the account's current one, never past it.
    @State private var away: Int

    /// `today` is the athlete's local date. `hasUnsent`: this device holds
    /// something the server has not seen, so it is not in the sums.
    public init(reads: any WeekReviewReads, timeZone: TimeZone, unit: LoadUnit, today: String, hasUnsent: Bool = false, reload: Int,
                openLift: ((String, String) -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.hasUnsent = hasUnsent
        self.reload = reload
        self.openLift = openLift
        _away = State(initialValue: WeekReview.opensOn(today))
    }

    public var body: some View {
        let reads = reads, today = today, monday = WeekReview.monday(away, today: today)
        VStack(spacing: 0) {
            weekSwitch(monday)
            // A new identity per week, so one never shows under another's name.
            ReadView(reload: reload, timeZone: timeZone, load: { await WeekReviewFacts.read(reads, monday: monday, today: today) }) { facts in
                WeekReviewPage(model: WeekReview.build(facts, unit: unit, timeZone: timeZone), hasUnsent: hasUnsent && away >= -1, openLift: openLift,
                               size: BigWeekCard(reads: reads, monday: monday, today: today, timeZone: timeZone, saysHold: false, reload: reload))
            }
            .id(monday)
        }
        .screenTitle("Your week")
    }

    private func weekSwitch(_ monday: String) -> some View {
        HStack(spacing: 8) {
            step("Earlier week", "chevron.left", by: -1).disabled(away <= 1 - WeekReview.reach)
            VStack(spacing: 2) {
                Text(WeekReview.title(away, today: today)).font(Words.heading)
                Text(WeekReview.range(monday)).font(Words.note).foregroundStyle(Theme.textDim)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("week-review-title")
            step("Later week", "chevron.right", by: 1).disabled(away >= 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func step(_ name: String, _ symbol: String, by weeks: Int) -> some View {
        Button { away += weeks } label: { Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .accessibilityLabel(name)
    }
}

struct WeekReviewPage: View {
    let model: WeekReview
    let hasUnsent: Bool
    let openLift: ((String, String) -> Void)?
    var size: BigWeekCard?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let remark = model.remark, remark.isSafety { safety(remark) }
                done
                size
                if !model.lifts.isEmpty { lifts }
                if let remark = model.remark, !remark.isSafety { noticing(remark) }
                if let body = model.body { signals(body) }
                if !model.coming.isEmpty { coming }
                if let unread = model.unread { NoteText(unread).accessibilityIdentifier("week-review-unread") }
            }
            .padding(16)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    /// The app's own safety line, as Today draws it.
    private func safety(_ remark: WeekReview.Remark) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger).accessibilityLabel("Safety")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: remark.text).font(Words.strong)
                if let detail = remark.detail { Text(verbatim: detail).font(Words.plain) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.text)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var done: some View {
        if !model.days.isEmpty || !model.done.isEmpty || model.nothing != nil || hasUnsent {
            CardFrame(title: WeekReview.doneTitle) {
                if !model.days.isEmpty {
                    // Seven columns have only so much room for a letter.
                    WeekStrip(days: model.days).frame(maxWidth: .infinity).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
                ForEach(model.done) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let modality = line.modality { ModalityMark(modality: modality, filled: true) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.title).font(Words.strong)
                            Text(line.value).font(Words.plain)
                            if let detail = line.detail { Text(detail).font(Words.note).foregroundStyle(Theme.textDim) }
                        }
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let nothing = model.nothing { NoteText(nothing) }
                if hasUnsent { NoteText(WeekReview.unsent) }
            }
        }
    }

    private var lifts: some View {
        CardFrame(title: WeekReview.liftsTitle) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.lifts) { line in
                    if line.id != model.lifts.first?.id { Divider() }
                    NoticeRow(line: line, openLift: openLift)
                }
            }
        }
    }

    private func noticing(_ remark: WeekReview.Remark) -> some View {
        CardFrame(title: TrendsBlock.noticing.title) {
            if let lift = remark.lift { NoticeRow(line: lift, openLift: openLift) }
        }
    }

    private func signals(_ body: BodyModel) -> some View {
        CardFrame(title: model.bodyTitle) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(body.rows) { row in
                    if row.id != body.rows.first?.id { Divider() }
                    ValueRow(title: row.title, value: row.value, left: row.note, right: row.judged) { EmptyView() }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.spoken)
                }
            }
            if let source = body.source { NoteText(source) }
        }
    }

    private var coming: some View {
        CardFrame(title: model.comingTitle) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(model.coming) { day in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(day.title).font(Words.noteStrong).foregroundStyle(Theme.textDim)
                        ForEach(day.items) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                if let modality = item.modality {
                                    ModalityMark(modality: modality, filled: item.isDone)
                                } else {
                                    Image(systemName: "flag.checkered").font(Words.small)
                                }
                                Text(verbatim: item.text).font(Words.plain).fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(item.spoken)
                        }
                    }
                }
            }
        }
    }
}
#endif
