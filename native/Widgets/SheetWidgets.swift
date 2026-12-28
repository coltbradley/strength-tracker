// This week, the next race, last night and the last route. Each reads the one
// small file the app wrote for it and nothing else: no network, no token, no
// database. What a face says on a day is decided in StrengthPresentation
// (GlanceSheet); here it is only drawn.

import StrengthPresentation
import StrengthStyle
import SwiftUI
import WidgetKit

struct SheetEntry<Part: GlancePart>: TimelineEntry {
    let date: Date
    let sheet: GlanceSheet<Part>?

    /// The account's day, by the calendar the file carries.
    var day: String { Dates.localDate(date, sheet?.timeZone ?? .current) }

    static var sample: SheetEntry {
        let sheet = Part.sample
        return SheetEntry(date: Dates.instant("\(sheet.readOn)T12:00:00Z") ?? Date(), sheet: sheet)
    }
}

struct SheetProvider<Part: GlancePart>: TimelineProvider {
    /// Its words change when the day does.
    var changesByDay = true

    func placeholder(in context: Context) -> SheetEntry<Part> { .sample }

    func getSnapshot(in context: Context, completion: @escaping (SheetEntry<Part>) -> Void) {
        let sheet = GlanceShelf.shared?.read(Part.self)
        completion(context.isPreview && sheet == nil ? .sample : SheetEntry(date: Date(), sheet: sheet))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SheetEntry<Part>>) -> Void) {
        let sheet = GlanceShelf.shared?.read(Part.self), now = Date()
        // The app asks for a new one whenever it wrote something else.
        guard changesByDay, let sheet else { return completion(Timeline(entries: [SheetEntry(date: now, sheet: sheet)], policy: .never)) }
        let moments = GlanceTimeline.days(now: now, zone: sheet.timeZone)
        completion(Timeline(entries: moments.map { SheetEntry(date: $0, sheet: sheet) }, policy: .after(moments.count > 1 ? moments[1] : now + 86_400)))
    }
}

private extension View {
    /// Paper behind it, and one tap to its page.
    func paper(_ place: GlancePlace) -> some View {
        containerBackground(Theme.paper, for: .widget).widgetURL(place.url)
    }

    /// One thing to VoiceOver, in whole words.
    func said(_ words: String) -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(words)
    }

    func fills(_ alignment: Alignment = .topLeading) -> some View { frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment) }

    /// One line that gives way a little before it is cut, and never below 11 points.
    func oneLine(_ least: CGFloat = 0.92) -> some View { lineLimit(1).minimumScaleFactor(least) }
}

private struct Eyebrow: View {
    let text: String
    var color = Theme.info

    var body: some View { Text(verbatim: text).eyebrow(color, size: 11, weight: .bold).oneLine().widgetAccentable() }
}

/// Nothing to show, said plainly, at any size.
private struct NoteFace: View {
    let note: GlanceNote
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: Label { Text(verbatim: note.title) } icon: { Image(systemName: note.symbol) }
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: note.symbol).font(.system(size: 22, weight: .semibold)).widgetAccentable()
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: note.title).font(Words.plainStrong).oneLine(0.75).widgetAccentable()
                    Text(verbatim: note.detail).font(Words.small).lineLimit(2).minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Eyebrow(text: note.eyebrow, color: Theme.textDim)
                    Spacer(minLength: 0)
                    Text(verbatim: note.title).font(Words.strong).foregroundStyle(Theme.text).lineLimit(2).minimumScaleFactor(0.85)
                    Text(verbatim: note.detail).font(Words.small).foregroundStyle(Theme.textDim).lineLimit(3).minimumScaleFactor(0.85)
                }
                .fills()
            }
        }
        .said(note.spoken)
    }
}

// MARK: This week

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: GlanceWeek.file, provider: SheetProvider<GlanceWeek>()) { entry in
            let shown = GlanceWeek.face(entry.sheet, on: entry.day)
            Group {
                switch shown {
                case .face(let week): WeekFace(week: week).paper(week.place)
                case .note(let note): NoteFace(note: note).paper(note.place)
                }
            }
        }
        .configurationDisplayName("This week")
        .description("Time and distance run, beside last week by the same day. In winter, your ski season.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

private struct WeekFace: View {
    let week: GlanceWeek
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label { Text(verbatim: week.short) } icon: { Image(systemName: symbol) }.privacySensitive()
            case .accessoryRectangular: rectangular
            case .systemMedium where !week.isSkiOnly: medium
            default: if week.isSkiOnly { ski } else { small }
            }
        }
        .said(week.spoken)
    }

    private var symbol: String { week.isSkiOnly ? "figure.skiing.downhill" : "figure.run" }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label { Text(verbatim: week.eyebrow) } icon: { Image(systemName: symbol) }.font(Words.smallStrong).lineLimit(1)
            Text(verbatim: week.short).font(Words.plainStrong).oneLine(0.75).widgetAccentable()
            Text(verbatim: week.shortNote).font(Words.small).oneLine()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Eyebrow(text: week.eyebrow)
            if let time = week.figures.first { BigFigure(pieces: time.pieces, size: 34) }
            if let way = week.figures.dropFirst().first {
                Text(verbatim: way.words).font(Words.plainStrong).foregroundStyle(Theme.text).oneLine(0.75)
            }
            DayBars(days: week.days).frame(maxHeight: .infinity)
        }
        .fills()
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            HStack(alignment: .bottom, spacing: Tokens.s8) {
                VStack(alignment: .leading, spacing: 1) {
                    Eyebrow(text: week.eyebrow)
                    Spacer(minLength: Tokens.s2)
                    ForEach(Array(week.figures.enumerated()), id: \.offset) { i, figure in
                        BigFigure(pieces: figure.pieces, size: i == 0 ? 32 : 21)
                        Text(verbatim: figure.noteByDay).font(Words.smallStrong).foregroundStyle(Theme.text).oneLine()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DayBars(days: week.days).frame(maxWidth: .infinity)
            }
            HStack(spacing: Tokens.s4) {
                // The snow in its season; else what the outline is.
                Text(verbatim: week.counts).layoutPriority(1)
                Spacer(minLength: 0)
                if let ski = week.ski {
                    Label { Text(verbatim: ski.line) } icon: { Image(systemName: "figure.skiing.downhill") }.labelStyle(.titleAndIcon)
                } else {
                    Text("Outline: last week")
                }
            }
            .font(Words.small).foregroundStyle(Theme.textDim).oneLine()
        }
        .fills()
    }

    /// No run in two weeks, and snow.
    private var ski: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Eyebrow(text: week.eyebrow)
            Spacer(minLength: 0)
            Image(systemName: symbol).font(.system(size: 26, weight: .semibold)).foregroundStyle(Theme.info).widgetAccentable()
            Text(verbatim: week.ski?.count ?? "").font(Words.heading).foregroundStyle(Theme.text).oneLine(0.75)
            Text(verbatim: week.ski?.height ?? "").font(Words.plainStrong).foregroundStyle(Theme.text).oneLine(0.75)
            Text(verbatim: week.ski?.last ?? "").font(Words.small).foregroundStyle(Theme.textDim).oneLine()
        }
        .fills()
    }
}

/// "142 min": the number large, its unit beside it.
private struct BigFigure: View {
    let pieces: [RunTotals.Piece]
    let size: CGFloat

    var body: some View {
        words.foregroundStyle(Theme.text).oneLine(0.6)
    }

    private var words: Text {
        var all = Text(verbatim: "")
        for (i, piece) in pieces.enumerated() {
            let number = Text(verbatim: (i > 0 ? " " : "") + piece.number).font(Typeface.sans(size, .black, relativeTo: .title))
            let unit = Text(verbatim: " " + piece.unit).font(Words.plainStrong)
            all = all + number + unit
        }
        return all
    }
}

/// Minutes a day: filled is this week, the outline last week. The two are told
/// apart by shape, so also where the system takes the colours away.
private struct DayBars: View {
    let days: [GlanceWeek.Day]

    var body: some View {
        VStack(spacing: Tokens.s1) {
            GeometryReader { box in
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(days) { day in
                        let wide = box.size.width / CGFloat(max(1, days.count))
                        ZStack(alignment: .bottom) {
                            if day.before > 0 {
                                RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.textDim, lineWidth: 1)
                                    .frame(width: wide * 0.72, height: max(3, box.size.height * day.before))
                            }
                            if let now = day.now, now > 0 {
                                RoundedRectangle(cornerRadius: 2).fill(Theme.info)
                                    .frame(width: wide * 0.46, height: max(3, box.size.height * now)).widgetAccentable()
                            }
                        }
                        .frame(width: wide, height: box.size.height, alignment: .bottom)
                    }
                }
            }
            Rectangle().fill(Theme.rule).frame(height: 1)
            HStack(spacing: 0) {
                ForEach(days) { day in
                    Text(verbatim: day.letter).font(Typeface.fixed(11, day.isLast ? .bold : .regular, isMono: true))
                        .foregroundStyle(day.isLast ? Theme.text : Theme.textDim).frame(maxWidth: .infinity)
                }
            }
        }
    }
}

// MARK: The next race

struct RaceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: GlanceRaces.file, provider: SheetProvider<GlanceRaces>()) { entry in
            let shown = GlanceRaces.face(entry.sheet, on: entry.day)
            Group {
                switch shown {
                case .face(let race): RaceFace(race: race).paper(race.place)
                case .note(let note): NoteFace(note: note).paper(note.place)
                }
            }
        }
        .configurationDisplayName("Next race")
        .description("The days to your main race, or to the next one.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

private struct RaceFace: View {
    let race: GlanceRaces.Face
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: Label { Text(verbatim: race.inline) } icon: { Image(systemName: "flag.checkered") }.privacySensitive()
            case .accessoryCircular: circular.privacySensitive()
            case .accessoryRectangular: rectangular.privacySensitive()
            case .systemMedium: medium
            default: small
            }
        }
        .said(race.spoken)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                if race.unit == nil {
                    Image(systemName: "flag.checkered").font(.system(size: 16, weight: .semibold))
                    Text(verbatim: race.figure).font(Words.smallStrong).oneLine(0.6)
                } else {
                    Text(verbatim: race.figure).font(Typeface.fixed(24, .black)).oneLine(0.6).widgetAccentable()
                    Text("days").font(Typeface.fixed(11, .bold))
                }
            }
            .padding(Tokens.s2)
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label { Text(verbatim: race.unit == nil ? race.figure : "\(race.wait) to go") } icon: { Image(systemName: "flag.checkered") }
                .font(Words.plainStrong).oneLine(0.75).widgetAccentable()
            Text(verbatim: race.name).font(Words.smallStrong).oneLine()
            Text(verbatim: race.day).font(Words.small).oneLine()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var count: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: race.figure).font(Typeface.sans(race.unit == nil ? 27 : 52, .black, relativeTo: .largeTitle))
                .foregroundStyle(Theme.text).oneLine(0.6).widgetAccentable()
            if let unit = race.unit { Text(verbatim: unit).font(Words.smallStrong).foregroundStyle(Theme.text).oneLine() }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: race.eyebrow, color: Theme.accent)
            Spacer(minLength: 0)
            count
            Spacer(minLength: 0)
            Text(verbatim: race.name).font(Words.plainStrong).foregroundStyle(Theme.text).lineLimit(race.unit == nil ? 2 : 1).minimumScaleFactor(0.75)
            Text(verbatim: race.day).font(Words.small).foregroundStyle(Theme.textDim).oneLine()
        }
        .fills()
    }

    private var medium: some View {
        HStack(alignment: .bottom, spacing: Tokens.s8) {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: race.eyebrow, color: Theme.accent)
                Spacer(minLength: 0)
                count
            }
            .frame(width: 112, alignment: .leading)
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Text(verbatim: race.name).font(Words.strong).foregroundStyle(Theme.text).lineLimit(race.onTrack == nil ? 2 : 1).minimumScaleFactor(0.75)
                Text(verbatim: race.day).font(Words.small).foregroundStyle(Theme.textDim).oneLine()
                if let facts = race.facts { Text(verbatim: facts).font(Words.small).foregroundStyle(Theme.text).oneLine().padding(.top, Tokens.s2) }
                if let goal = race.goal { Text(verbatim: "Goal: \(goal)").font(Words.small).foregroundStyle(Theme.textDim).oneLine() }
                if let line = race.onTrack { Text(verbatim: line).font(Words.smallStrong).foregroundStyle(Theme.text).lineLimit(2).minimumScaleFactor(0.9) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .fills()
    }
}

// MARK: Last night

struct NightWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: GlanceNight.file, provider: SheetProvider<GlanceNight>()) { entry in
            let shown = GlanceNight.face(entry.sheet, on: entry.day)
            Group {
                switch shown {
                case .face(let night): NightFace(night: night).paper(.body)
                case .note(let note): NoteFace(note: note).paper(note.place)
                }
            }
        }
        .configurationDisplayName("Last night")
        .description("HRV and resting heart rate, each beside your own usual range.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

/// Health: hidden while the phone is locked.
private struct NightFace: View {
    let night: GlanceNight
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular: rectangular
            case .systemMedium: medium
            default: small
            }
        }
        .privacySensitive()
        .said(night.spoken)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: night.eyebrow)
            ForEach(night.rows) { row in
                Spacer(minLength: Tokens.s2)
                HStack(alignment: .firstTextBaseline, spacing: Tokens.s2) {
                    // Neither is ever cut; the figure, which is larger, gives way first.
                    Text(verbatim: row.title).font(Words.smallStrong).foregroundStyle(Theme.text).oneLine(0.8).layoutPriority(1)
                    Spacer(minLength: 0)
                    value(row, 20)
                }
                if let at = row.at { Ruler(at: at).padding(.vertical, 1) }
                words(row, Words.small, Theme.textDim)
            }
            if night.rows.count < 2 { Spacer(minLength: 0) }
        }
        .fills()
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: night.eyebrow)
            Spacer(minLength: Tokens.s2)
            HStack(alignment: .top, spacing: Tokens.s8) {
                ForEach(night.rows) { row in
                    VStack(alignment: .leading, spacing: Tokens.s1) {
                        Text(verbatim: row.title).font(Words.small).foregroundStyle(Theme.textDim).oneLine()
                        value(row, 30)
                        if let at = row.at {
                            Ruler(at: at)
                            HStack(spacing: 0) {
                                // Under the ends of the range, which is the middle third.
                                ForEach([row.low, row.high], id: \.self) { end in
                                    Text(verbatim: end ?? "").font(Words.small).foregroundStyle(Theme.textDim).oneLine().frame(maxWidth: .infinity)
                                }
                            }
                        }
                        words(row, Words.smallStrong, Theme.text)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .fills()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(verbatim: night.eyebrow).font(Words.smallStrong).lineLimit(1)
            ForEach(night.rows) { row in
                VStack(spacing: 0) {
                    HStack(spacing: Tokens.s2) {
                        Text(verbatim: row.title).font(Words.small).oneLine()
                        Spacer(minLength: 0)
                        Text(verbatim: row.value).font(Words.smallStrong).oneLine().widgetAccentable()
                    }
                    if let at = row.at { Ruler(at: at, dot: 6) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func value(_ row: GlanceNight.Row, _ size: CGFloat) -> some View {
        Text(verbatim: row.value).font(Typeface.sans(size, .black, relativeTo: .title2)).foregroundStyle(Theme.text).oneLine(0.6)
    }

    /// The sentence says above or below; no colour does.
    private func words(_ row: GlanceNight.Row, _ font: Font, _ color: Color) -> some View {
        Text(verbatim: row.words).font(font).foregroundStyle(color).oneLine()
    }
}

/// The night's dot on its range, which is the thick middle.
private struct Ruler: View {
    let at: Double
    var dot: CGFloat = 10

    var body: some View {
        GeometryReader { box in
            let band = GlanceNight.band, wide = box.size.width, middle = box.size.height / 2
            Capsule().fill(Theme.rule).frame(width: wide, height: 2).position(x: wide / 2, y: middle)
            Capsule().fill(Theme.info.opacity(0.35)).frame(width: wide * (band.upperBound - band.lowerBound), height: dot * 0.8)
                .position(x: wide * (band.lowerBound + band.upperBound) / 2, y: middle).widgetAccentable()
            Circle().fill(Theme.text).frame(width: dot, height: dot)
                .position(x: min(max(wide * at, dot / 2), wide - dot / 2), y: middle)
        }
        .frame(height: dot)
    }
}

// MARK: The last route

struct RouteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: GlanceRoute.file, provider: SheetProvider<GlanceRoute>(changesByDay: false)) { entry in
            let shown = GlanceRoute.face(entry.sheet)
            Group {
                switch shown {
                case .face(let route): RouteFace(route: route).paper(.activity(route.id))
                case .note(let note): NoteFace(note: note).paper(note.place)
                }
            }
        }
        .configurationDisplayName("Last route")
        .description("The line of your last run or ski day.")
        // The Home Screen's sizes only.
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Where someone was: hidden while the phone is locked.
private struct RouteFace: View {
    let route: GlanceRoute
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .systemLarge: large
            case .systemMedium: medium
            default: small
            }
        }
        .privacySensitive()
        .said(route.spoken)
    }

    private var day: some View { Text(verbatim: route.day).font(Words.small).foregroundStyle(Theme.textDim).oneLine() }

    private var small: some View {
        VStack(alignment: .leading, spacing: 1) {
            RouteLines(route: route, width: 2.6).padding(.bottom, Tokens.s4)
            HStack(alignment: .firstTextBaseline, spacing: Tokens.s2) {
                if let first = route.figures.first { Text(verbatim: first.value).font(Words.plainStrong).foregroundStyle(Theme.text).layoutPriority(1) }
                if let second = route.figures.dropFirst().first { Text(verbatim: short(second)).font(Words.small).foregroundStyle(Theme.textDim) }
            }
            .oneLine()
            day
        }
        .fills()
    }

    private var medium: some View {
        HStack(spacing: Tokens.s8) {
            RouteLines(route: route, width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Eyebrow(text: route.day)
                Text(verbatim: route.title).font(Words.plainStrong).foregroundStyle(Theme.text).lineLimit(2).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                ForEach(Array(route.figures.enumerated()), id: \.offset) { i, figure in
                    if i == 0 {
                        Text(verbatim: figure.value).font(Typeface.sans(22, .black, relativeTo: .title2)).foregroundStyle(Theme.text).oneLine(0.6)
                    } else {
                        Text(verbatim: short(figure)).font(Words.small).foregroundStyle(i == 1 ? Theme.text : Theme.textDim).oneLine()
                    }
                }
            }
            .frame(width: 118, alignment: .leading)
        }
        .fills()
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Eyebrow(text: route.day)
            Text(verbatim: route.title).font(Words.strong).foregroundStyle(Theme.text).oneLine(0.75)
            RouteLines(route: route, width: 3.6).padding(.vertical, Tokens.s6)
            HStack(alignment: .top, spacing: Tokens.s4) {
                ForEach(route.figures) { figure in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: figure.value).font(Words.plainStrong).foregroundStyle(Theme.text).oneLine(0.75)
                        Text(verbatim: figure.label).font(Words.small).foregroundStyle(Theme.textDim).oneLine()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .fills()
    }

    /// "1:52:10" says what it is; "14" does not.
    private func short(_ figure: GlanceRoute.Figure) -> String { figure.label == "Time" ? figure.value : "\(figure.value) \(figure.label.lowercased())" }
}

/// The shape as large as fits, north up. On a run a ring is the start and a dot
/// the end; on a ski day the lifts are dotted.
private struct RouteLines: View {
    let route: GlanceRoute
    let width: CGFloat

    var body: some View {
        GeometryReader { box in
            let fit = Fit(route: route, size: box.size, margin: width * 2)
            path(fit, isLift: true).stroke(Theme.textDim, style: StrokeStyle(lineWidth: width * 0.55, lineCap: .round, dash: [0.1, width * 1.6]))
            let marks = ends(fit)
            // Holes in the line, not paper over it: a tinted widget has one ink, and paper would be drawn in it.
            path(fit, isLift: false).stroke(Theme.info, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                .mask { clear(marks, box.size) }
                .widgetAccentable()
            if let marks {
                disc(marks.start, width * 3).subtracting(disc(marks.finish, width * 3.7)).stroke(Theme.text, lineWidth: width * 0.7)
                disc(marks.finish, width * 2.7).fill(Theme.text)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func ends(_ fit: Fit) -> (start: CGPoint, finish: CGPoint)? {
        guard !route.lines.contains(where: \.isLift), let from = route.lines.first?.points, let to = route.lines.last?.points, from.count > 1, to.count > 1 else { return nil }
        return (fit.point(from[0], from[1]), fit.point(to[to.count - 2], to[to.count - 1]))
    }

    private func disc(_ at: CGPoint, _ wide: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: at.x - wide / 2, y: at.y - wide / 2, width: wide, height: wide))
    }

    /// Everything but the start and a rim around the finish.
    private func clear(_ ends: (start: CGPoint, finish: CGPoint)?, _ size: CGSize) -> Path {
        let all = Path(CGRect(origin: .zero, size: size))
        guard let ends else { return all }
        return all.subtracting(disc(ends.start, width * 3)).subtracting(disc(ends.finish, width * 3.7))
    }

    private func path(_ fit: Fit, isLift: Bool) -> Path {
        Path { p in
            for line in route.lines where line.isLift == isLift && line.points.count > 3 {
                p.move(to: fit.point(line.points[0], line.points[1]))
                for i in stride(from: 2, to: line.points.count - 1, by: 2) { p.addLine(to: fit.point(line.points[i], line.points[i + 1])) }
            }
        }
    }

    private struct Fit {
        let scale: CGFloat, left: CGFloat, top: CGFloat

        /// The marks at the ends stand out past the line, so it keeps a margin.
        init(route: GlanceRoute, size: CGSize, margin: CGFloat) {
            let wide = CGFloat(max(1, route.width)), high = CGFloat(max(1, route.height))
            scale = max(0, min((size.width - 2 * margin) / wide, (size.height - 2 * margin) / high))
            left = (size.width - wide * scale) / 2
            top = (size.height - high * scale) / 2
        }

        func point(_ x: Int, _ y: Int) -> CGPoint { CGPoint(x: left + CGFloat(x) * scale, y: top + CGFloat(y) * scale) }
    }
}
