// Today and Week (ST-133; frames T1 to T8, W1 to W3, M1 to M3 in
// docs/design-log/2026-12-08-native-frames). Read-only. Every word, number and
// order shown is decided in StrengthPresentation. Modality is a shape: a
// square is a lift, a circle a run; filled is done, an outline is planned.

#if canImport(SwiftUI)
import StrengthCore
import StrengthPresentation
import StrengthReads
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
                    Text(model.date).font(.subheadline).foregroundStyle(.secondary)
                    if let old = model.outOfDate { Text(old).font(.callout.weight(.semibold)) }
                    HStack(alignment: .firstTextBaseline) {
                        if model.isSafety { Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel("Safety") }
                        Text(model.verdict).font(.title2.weight(.semibold))
                    }
                    if let detail = model.verdictDetail { Text(detail).font(.callout).foregroundStyle(.secondary) }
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
            Text("At a glance").font(.headline)
            ForEach(model.glance) { GlanceLineView(line: $0) }
        }
    }
}

struct FocusView: View {
    let focus: FocusLine
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(focus.title).font(.subheadline.weight(.semibold))
            Text(focus.detail).font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct TodaySideView: View {
    let side: TodaySide

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(side.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if side.items.isEmpty {
                Text(side.empty).font(side.leads ? .title3.weight(.semibold) : .headline)
            }
            ForEach(side.items) { TrainingItemView(item: $0, prominent: side.leads) }
            if let note = side.note { Text(note).font(.callout).foregroundStyle(.secondary) }
            Text(side.counts).font(.callout).monospacedDigit()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(side.leads ? 0.6 : 0.25), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct WeekStrip: View {
    let days: [StripDay]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(days) { day in
                VStack(spacing: 4) {
                    Text(day.letter).font(.caption.weight(.semibold))
                    HStack(spacing: 3) {
                        ForEach(Array(day.marks.enumerated()), id: \.offset) { ModalityMark(modality: $1.modality, filled: $1.filled) }
                    }
                    .frame(height: 10)
                    Text(day.number).font(.caption).monospacedDigit()
                }
                .frame(maxWidth: 64)
                .padding(.vertical, 6)
                .background(day.isToday ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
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
            Text(line.label).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.value)
                if let detail = line.detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 8)
        .overlay(alignment: .leading) {
            if line.flagged { Rectangle().fill(.primary).frame(width: 3) }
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
            case (.lift, true): Rectangle().fill(.primary)
            case (.lift, false): Rectangle().strokeBorder(.primary, lineWidth: 1.5)
            case (.run, true): Circle().fill(.primary)
            case (.run, false): Circle().strokeBorder(.primary, lineWidth: 1.5)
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
                    Text(item.title).font(prominent ? .title3.weight(.semibold) : .headline)
                    if let tag = item.tag {
                        Text(tag).font(.caption)
                            .padding(.horizontal, 5)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary))
                    }
                }
                Text([item.stateText, item.load].compactMap { $0 }.joined(separator: " · ")).font(.callout)
                if let facts = item.facts { Text(facts).font(.callout).foregroundStyle(.secondary) }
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
    let reload: Int

    /// Weeks from the account's current one.
    @State private var offset = 0

    public init(reads: any TrainingWeekReads, timeZone: TimeZone, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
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
                WeekView(model: WeekModel.build(week, now: Date()))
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
                    Text(model.title).font(.title2.weight(.semibold))
                    Text(model.range).foregroundStyle(.secondary)
                    if let old = model.outOfDate { Text(old).font(.callout.weight(.semibold)) }
                    FocusView(focus: model.focus).padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.days) { day in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(day.title)
                                .font(.callout.weight(day.isToday ? .bold : .regular))
                                .frame(width: 92, alignment: .leading)
                            VStack(alignment: .leading, spacing: 8) {
                                if day.items.isEmpty { Text(day.empty).font(.callout).foregroundStyle(.secondary) }
                                ForEach(day.items) { TrainingItemView(item: $0) }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(day.isToday ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear))
                        Divider()
                    }
                    Text(model.note).font(.callout).foregroundStyle(.secondary).padding(8)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Totals").font(.headline)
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
