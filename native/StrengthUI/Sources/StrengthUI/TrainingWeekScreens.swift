// Today and Week (ST-133; frames T1 to T8, W1 to W3, M1 to M3 in
// docs/design-log/2026-12-08-native-frames). Read-only. Every word, number and
// order shown is decided in StrengthPresentation. Modality is a shape: a
// square is a lift, a circle a run; filled is done, an outline is planned.

#if canImport(SwiftUI)
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

// MARK: Today

public struct TodayScreen: View {
    let reads: any TrainingWeekReads
    let unit: LoadUnit
    /// Only for the "saved at" time in the freshness banner.
    let timeZone: TimeZone
    let reload: Int

    @State private var dayChanges = 0

    public init(reads: any TrainingWeekReads, unit: LoadUnit, timeZone: TimeZone, reload: Int) {
        self.reads = reads
        self.unit = unit
        self.timeZone = timeZone
        self.reload = reload
    }

    public var body: some View {
        let reads = reads
        ReadView(reload: reload + dayChanges, timeZone: timeZone, load: { await reads.today() }) { week in
            // Left open overnight, the account's day moves on: read again.
            TimelineView(.everyMinute) { context in
                TodayView(model: TodayModel.build(week, unit: unit, now: context.date))
                    .onChange(of: TodayModel.accountDay(week, now: context.date)) { dayChanges += 1 }
            }
        }
        .navigationTitle("Today")
    }
}

struct TodayView: View {
    let model: TodayModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.date).font(Words.note).foregroundStyle(Theme.textDim)
                    if let old = model.outOfDate { Text(old).font(Words.plainStrong) }
                    HStack(alignment: .firstTextBaseline) {
                        if model.isSafety { Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel("Safety") }
                        Text(model.verdict).font(Words.title)
                    }
                    if let detail = model.verdictDetail { Text(detail).font(Words.plain).foregroundStyle(Theme.textDim) }
                    FocusView(focus: model.focus).padding(.top, 6)
                }
                WeekStrip(days: model.strip)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 20) {
                        sides.frame(minWidth: 360, maxWidth: .infinity)
                        glance.frame(minWidth: 320, maxWidth: .infinity)
                    }
                    VStack(alignment: .leading, spacing: 20) {
                        sides
                        glance
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 1100, alignment: .leading)
            .textSelection(.enabled)
        }
    }

    var sides: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.sides) { TodaySideView(side: $0) }
        }
    }

    var glance: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("At a glance").font(Words.strong)
            ForEach(model.glance) { GlanceLineView(line: $0) }
        }
    }
}

struct FocusView: View {
    let focus: FocusLine
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(focus.title).font(Words.noteStrong)
            Text(focus.detail).font(Words.plain).foregroundStyle(Theme.textDim)
        }
    }
}

struct TodaySideView: View {
    let side: TodaySide

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(side.title).font(Words.smallStrong).foregroundStyle(Theme.textDim)
            if side.items.isEmpty {
                Text(side.empty).font(side.leads ? Words.heading : Words.strong)
            }
            ForEach(side.items) { TrainingItemView(item: $0, prominent: side.leads) }
            if let note = side.note { Text(note).font(Words.plain).foregroundStyle(Theme.textDim) }
            Text(side.counts).font(Words.plain).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .screenCard()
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

struct GlanceLineView: View {
    let line: GlanceLine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(line.label).font(Words.smallStrong).foregroundStyle(Theme.textDim).frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.value)
                if let detail = line.detail { Text(detail).font(Words.plain).foregroundStyle(Theme.textDim) }
            }
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 8)
        .overlay(alignment: .leading) {
            if line.flagged { Rectangle().fill(Theme.text).frame(width: 3) }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Shared pieces

struct ModalityMark: View {
    let modality: Modality
    let filled: Bool

    var body: some View {
        Group {
            switch (modality, filled) {
            case (.lift, true): Rectangle().fill(Theme.accent)
            case (.lift, false): Rectangle().strokeBorder(Theme.accent, lineWidth: 1.5)
            case (.run, true): Circle().fill(Theme.info)
            case (.run, false): Circle().strokeBorder(Theme.info, lineWidth: 1.5)
            }
        }
        .frame(width: 9, height: 9)
        .accessibilityHidden(true)
    }
}

struct TrainingItemView: View {
    let item: TrainingItem
    var prominent = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ModalityMark(modality: item.modality, filled: item.filled)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title).font(prominent ? Words.heading : Words.strong)
                    if let tag = item.tag {
                        Text(tag).font(Words.small)
                            .padding(.horizontal, 5)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.textDim))
                    }
                }
                Text([item.stateText, item.load].compactMap { $0 }.joined(separator: " · ")).font(Words.plain)
                if let facts = item.facts { Text(facts).font(Words.plain).foregroundStyle(Theme.textDim) }
            }
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Week

public struct WeekScreen: View {
    let reads: any TrainingWeekReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let reload: Int

    /// Weeks from the account's current one.
    @State private var offset = 0

    public init(reads: any TrainingWeekReads, timeZone: TimeZone, unit: LoadUnit, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.reload = reload
    }

    public var body: some View {
        let reads = reads
        let offset = offset
        VStack(spacing: 0) {
            HStack {
                #if os(macOS)
                Button("Earlier week", systemImage: "chevron.left") { self.offset -= 1 }
                Button("This week") { self.offset = 0 }.disabled(offset == 0)
                Button("Later week", systemImage: "chevron.right") { self.offset += 1 }
                Spacer()
                #else
                step("Earlier week", "chevron.left") { self.offset -= 1 }
                Spacer()
                Button { self.offset = 0 } label: { Text("This week").frame(minWidth: 88, minHeight: 44).contentShape(Rectangle()) }
                    .disabled(offset == 0)
                Spacer()
                step("Later week", "chevron.right") { self.offset += 1 }
                #endif
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            // A new identity per week, so one never shows under another's name.
            ReadView(reload: reload, timeZone: timeZone, load: { await reads.week(offset: offset) }) { week in
                WeekView(model: WeekModel.build(week, now: Date(), unit: unit))
            }
            .id(offset)
        }
        .navigationTitle("Week")
    }

    #if !os(macOS)
    func step(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .accessibilityLabel(name)
    }
    #endif
}

struct WeekView: View {
    let model: WeekModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title).font(Words.title)
                    Text(model.range).foregroundStyle(Theme.textDim)
                    if let old = model.outOfDate { Text(old).font(Words.plainStrong) }
                    FocusView(focus: model.focus).padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.days) { day in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(day.title)
                                .font(day.isToday ? Words.plainStrong : Words.plain)
                                .frame(width: 92, alignment: .leading)
                            VStack(alignment: .leading, spacing: 8) {
                                if day.items.isEmpty { Text(day.empty).font(Words.plain).foregroundStyle(Theme.textDim) }
                                ForEach(day.items) { TrainingItemView(item: $0) }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(day.isToday ? Theme.surfaceCurrent : Color.clear)
                        Divider()
                    }
                    Text(model.note).font(Words.plain).foregroundStyle(Theme.textDim).padding(8)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Totals").font(Words.strong)
                    ForEach(model.totals) { GlanceLineView(line: $0) }
                }
            }
            .padding(16)
            .frame(maxWidth: 900, alignment: .leading)
            .textSelection(.enabled)
        }
    }
}
#endif
