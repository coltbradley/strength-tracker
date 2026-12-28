// "Next workout" on the Home Screen and the Lock Screen. It reads one file the
// app wrote and nothing else: no network, no token, no database. Every word
// comes from StrengthPresentation (GlanceFace), a day at a time, so a file from
// yesterday never speaks for today.

import StrengthPresentation
import StrengthStyle
import SwiftUI
import WidgetKit

struct NextWorkoutEntry: TimelineEntry {
    let date: Date
    let face: GlanceFace
}

struct NextWorkoutProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextWorkoutEntry { NextWorkoutEntry(date: Date(), face: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (NextWorkoutEntry) -> Void) {
        let snapshot = GlanceFile.shared?.read()
        completion(context.isPreview && snapshot == nil ? placeholder(in: context) : entry(snapshot, Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextWorkoutEntry>) -> Void) {
        let snapshot = GlanceFile.shared?.read(), now = Date()
        let moments = GlanceTimeline.moments(snapshot, now: now, zone: .current)
        // Asked again each day, so a phone that travelled gets its own midnights.
        let again = moments.count > 1 ? moments[1] : now.addingTimeInterval(86_400)
        completion(Timeline(entries: moments.map { entry(snapshot, $0) }, policy: .after(again)))
    }

    private func entry(_ snapshot: GlanceSnapshot?, _ date: Date) -> NextWorkoutEntry {
        NextWorkoutEntry(date: date, face: GlanceFace.build(snapshot, on: Dates.localDate(date, .current)))
    }
}

struct NextWorkoutWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "next-workout", provider: NextWorkoutProvider()) { entry in
            NextWorkoutView(face: entry.face)
                .containerBackground(Theme.paper, for: .widget)
                .widgetURL(entry.face.place.url)
        }
        .configurationDisplayName("Next workout")
        .description("What is planned next, and your week.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

struct NextWorkoutView: View {
    let face: GlanceFace
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .systemMedium: medium
        default: small
        }
    }

    private var small: some View {
        GlanceWords(face: face, most: 2, isWide: false)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(face.spoken)
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            GlanceWords(face: face, most: 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(face.spoken)
            if !face.week.isEmpty { GlanceMarks(week: face.week) }
        }
    }

    private var inline: some View {
        Label { Text(verbatim: face.inline) } icon: { Image(systemName: face.symbol) }
            .privacySensitive()
            .accessibilityLabel(face.spoken)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Image(systemName: face.symbol).font(.system(size: 18, weight: .semibold)).widgetAccentable()
                Text(verbatim: face.word).font(Words.smallStrong).lineLimit(1).minimumScaleFactor(0.9)
            }
            .padding(Tokens.s2)
        }
        .privacySensitive()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.spoken)
    }

    private var rectangular: some View {
        let first = face.lifts.first
        return VStack(alignment: .leading, spacing: 1) {
            Label { Text(verbatim: face.eyebrow) } icon: { Image(systemName: face.symbol) }
                .font(Words.smallStrong).lineLimit(1)
            Text(verbatim: face.title).font(Words.plainStrong).lineLimit(1).minimumScaleFactor(0.85).widgetAccentable()
            if let line = first.map({ "\($0.name) \($0.plan)" }) ?? face.detail {
                Text(verbatim: line).font(Words.small).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.spoken)
    }
}

/// Seven days: lifting above, running below, each row led by its symbol, so the
/// two are told apart where the system takes the colours away.
struct GlanceMarks: View {
    let week: [GlanceMark]

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(spacing: Tokens.s2) {
                symbol("dumbbell.fill", Theme.accent)
                symbol("figure.run", Theme.info)
            }
            .frame(width: 16)
            ForEach(week) { day in
                VStack(spacing: Tokens.s2) {
                    Text(verbatim: day.letter).font(Typeface.mono(11, day.isToday ? .bold : .regular))
                        .foregroundStyle(day.isToday ? Theme.text : Theme.textDim)
                    mark(day.lifting, Theme.accent)
                    mark(day.running, Theme.info)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(day.spoken)
            }
        }
        // The words above grow with the text size; seven letters in a row cannot.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 9, weight: .semibold)).foregroundStyle(color)
            .frame(height: 9).widgetAccentable().accessibilityHidden(true)
    }

    @ViewBuilder private func mark(_ tone: GlanceMark.Tone?, _ color: Color) -> some View {
        switch tone {
        case .done?: Circle().fill(color).frame(width: 9, height: 9).widgetAccentable()
        case .planned?: Circle().strokeBorder(color, lineWidth: 1.5).frame(width: 9, height: 9).widgetAccentable()
        case nil: Circle().fill(Theme.rule).frame(width: 3, height: 3).frame(width: 9, height: 9)
        }
    }
}
