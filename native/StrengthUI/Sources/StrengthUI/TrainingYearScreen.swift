// "Year": every day trained as one picture, then the year in numbers, its
// months and its firsts and bests. Read-only. What counts, every word and
// every place in the picture is decided in StrengthPresentation
// (TrainingYear.swift), and worked out with the read, never while drawing.
// A kind is a shape as well as a colour, and size is time.

#if canImport(SwiftUI)
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct TrainingYearScreen: View {
    let reads: any TrainingYearReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let startsOn: Int
    let hasUnsent: Bool
    let reload: Int
    /// A workout or an activity.
    let open: (DeskPage) -> Void

    @State private var year: Int
    /// The first year with anything in it, once it is known.
    @State private var first: Int?
    /// What `reload` was when the page opened: a later one was asked for by hand.
    @State private var opened: Int

    /// `today` is the athlete's local date, `startsOn` the first day of a week
    /// (0 is Sunday). `hasUnsent`: this device holds what the server has not seen.
    public init(reads: any TrainingYearReads, timeZone: TimeZone, unit: LoadUnit, today: String, startsOn: Int, hasUnsent: Bool = false, reload: Int,
                open: @escaping (DeskPage) -> Void) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.startsOn = startsOn
        self.hasUnsent = hasUnsent
        self.reload = reload
        self.open = open
        _year = State(initialValue: Self.now(today))
        _opened = State(initialValue: reload)
    }

    private static func now(_ today: String) -> Int { Int(today.prefix(4)) ?? 2026 }

    public var body: some View {
        let reads = reads, today = today, year = year, unit = unit, zone = timeZone, startsOn = startsOn, again = reload != opened
        VStack(spacing: 0) {
            yearSwitch
            ReadView(reload: reload, timeZone: timeZone, load: { () async -> Cached<TrainingYear>? in
                guard let facts = await TrainingYearFacts.read(reads, year: year, today: today, again: again) else { return nil }
                let made = TrainingYear.build(facts.value, unit: unit, timeZone: zone, startsOn: startsOn)
                return Cached(value: made, fetchedAt: facts.fetchedAt, stale: facts.stale)
            }) { model in
                TrainingYearPage(model: model, hasUnsent: hasUnsent && year == Self.now(today), open: open)
                    .onChange(of: model.firstYear, initial: true) { _, year in first = min(year, first ?? year) }
            }
            // A new identity for each, so one never shows under another's name or in another's unit.
            .id("\(year) \(unit.rawValue) \(startsOn) \(today)")
        }
        .screenTitle("Year")
    }

    private var yearSwitch: some View {
        let now = Self.now(today)
        return HStack(spacing: 8) {
            step("Earlier year", "chevron.left", by: -1).disabled(year <= first ?? now)
            Menu {
                Picker("Year", selection: $year) {
                    ForEach(Array((min(first ?? now, year)...now).reversed()), id: \.self) { Text(verbatim: String($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: String(year)).font(Words.title).monospacedDigit()
                    Image(systemName: "chevron.up.chevron.down").font(Words.plain).accessibilityHidden(true)
                }
                .foregroundStyle(Theme.text)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Year, \(String(year))")
            .accessibilityIdentifier("year-choose")
            .frame(maxWidth: .infinity)
            step("Later year", "chevron.right", by: 1).disabled(year >= now)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private func step(_ name: String, _ symbol: String, by years: Int) -> some View {
        Button { year += years } label: { Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.borderless)
            .accessibilityLabel(name)
    }
}

/// The way in, from Trends.
struct YearLink: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your year").font(Words.strong).foregroundStyle(Theme.text)
                    Text("Every day you trained, in one picture").font(Words.note).foregroundStyle(Theme.textDim)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .screenCard()
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityIdentifier("open-year")
    }
}

// MARK: Marks

/// Square, circle, triangle, diamond.
struct YearShape: InsettableShape {
    let kind: YearKind
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> YearShape { YearShape(kind: kind, inset: inset + amount) }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        switch kind {
        case .lift: return Path(roundedRect: r.insetBy(dx: r.width * 0.05, dy: r.height * 0.05), cornerRadius: r.width * 0.12)
        case .run: return Path(ellipseIn: r)
        case .ski: return corners([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
        case .other: return corners([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)])
        }
    }

    private func corners(_ points: [CGPoint]) -> Path {
        var p = Path()
        p.addLines(points)
        p.closeSubpath()
        return p
    }
}

private func ink(_ kind: YearKind) -> Color {
    switch kind {
    case .lift: TrendInk.lift
    case .run: TrendInk.run
    case .ski: Theme.plate25
    case .other: TrendInk.other
    }
}

private struct KindMark: View {
    let kind: YearKind
    var body: some View {
        YearShape(kind: kind).fill(ink(kind)).frame(width: 11, height: 11).accessibilityHidden(true)
    }
}

private extension GraphicsContext {
    /// A day's marks in its square. The largest is at the back, and each has a
    /// thin edge of the card, so two that meet stay two.
    func drawMarks(_ marks: [TrainingYear.Mark], in square: CGRect, on ground: Color) {
        let places = TrainingYear.places(marks)
        for i in places.indices.sorted(by: { places[$0].side > places[$1].side }) {
            let p = places[i], w = square.width
            let at = CGRect(x: square.minX + p.x * w, y: square.minY + p.y * w, width: p.side * w, height: p.side * w)
            let line = max(1, w * 0.07), shape = YearShape(kind: marks[i].kind)
            if marks.count > 1 { stroke(shape.path(in: at), with: .color(ground), lineWidth: line * 2) }
            if marks[i].isUntimed {
                stroke(shape.inset(by: line / 2).path(in: at), with: .color(ink(marks[i].kind)), lineWidth: line)
            } else {
                fill(shape.path(in: at), with: .color(ink(marks[i].kind)))
            }
        }
    }
}

// MARK: The page

struct TrainingYearPage: View {
    let model: TrainingYear
    let hasUnsent: Bool
    let open: (DeskPage) -> Void

    @State private var month: Int?
    @State private var day: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollViewReader { place in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.isEmpty {
                        ContentUnavailableView("Nothing recorded in \(String(model.year))", systemImage: "calendar",
                                               description: Text(hasUnsent ? TrainingYear.unsent : "Workouts, runs and ski days show here, a mark a day."))
                    } else {
                        picture(place)
                    }
                    if !model.blocks.dropFirst().isEmpty { YearNumbers(model: model) }
                    if !model.isEmpty { YearMonths(model: model) }
                    if !model.bests.isEmpty { bests }
                    if !model.lifts.isEmpty { lifts }
                }
                .padding(16)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: The picture

    private var across: Int {
        #if os(macOS)
        4
        #else
        typeSize.isAccessibilitySize ? 2 : 3
        #endif
    }

    private func picture(_ place: ScrollViewProxy) -> some View {
        CardFrame(title: "Every day") {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(stride(from: 0, to: 12, by: across)), id: \.self) { from in
                    let row = Array(model.months.dropFirst(from).prefix(across))
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(row) { m in
                            MonthPicture(month: m, isOpen: m.id == month) { chosen in
                                withAnimation(.easeOut(duration: 0.2)) {
                                    month = m.id
                                    day = chosen?.id
                                }
                                // Under the row it is from, which may be the last on the screen.
                                Task { withAnimation { place.scrollTo("month") } }
                            }
                        }
                    }
                    if let m = row.first(where: { $0.id == month }) {
                        MonthDays(month: m, weekdays: model.weekdays, day: $day, open: open) { month = nil }
                            .id("month")
                    }
                }
            }
            key
            if hasUnsent { NoteText(TrainingYear.unsent) }
        }
    }

    private var key: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { names }
                VStack(alignment: .leading, spacing: 4) { names }
            }
            .accessibilityHidden(true)
            NoteText([TrainingYear.sizes, model.hasUntimed ? TrainingYear.untimed : nil, "Tap a month to open its days."].compactMap { $0 }.joined(separator: " "))
        }
    }

    private var names: some View {
        ForEach(model.kinds) { kind in
            HStack(spacing: 5) {
                KindMark(kind: kind)
                Text(kind.word).font(Words.note)
            }
        }
    }

    // MARK: Firsts and bests

    private var bests: some View {
        CardFrame(title: "Firsts and bests of the year") {
            VStack(spacing: 0) {
                ForEach(model.bests) { best in
                    if best.id != model.bests.first?.id { Divider() }
                    BestRow(best: best, hasMark: true) { open(best.page) }
                }
            }
        }
    }

    private var lifts: some View {
        CardFrame(title: "Main lifts") {
            ForEach(model.lifts) { lift in
                if lift.id != model.lifts.first?.id { Divider() }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: lift.name).font(Words.strong).accessibilityAddTraits(.isHeader)
                    ForEach(lift.bests) { best in BestRow(best: best, hasMark: false) { open(best.page) } }
                }
            }
            NoteText(TrainingYear.estimated)
        }
    }
}

/// One month as a picture. All of it is the target; a tap opens the month at
/// the trained day nearest to the finger.
private struct MonthPicture: View {
    let month: TrainingYear.Month
    let isOpen: Bool
    let open: (TrainingYear.Day?) -> Void

    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .caption) private var top: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(month.short).font(Words.smallStrong).foregroundStyle(month.isAhead ? Theme.textDim : Theme.text).frame(height: top)
            Canvas { context, size in
                let cell = size.width / 7
                for day in month.days where !day.isAhead {
                    let square = CGRect(x: CGFloat(day.column) * cell, y: CGFloat(day.row) * cell, width: cell, height: cell)
                    if day.marks.isEmpty {
                        // Only so that the weeks can be made out. A day without training is a day.
                        let dot = cell * 0.12
                        context.fill(Path(ellipseIn: CGRect(x: square.midX - dot / 2, y: square.midY - dot / 2, width: dot, height: dot)), with: .color(Theme.rule))
                    } else {
                        context.drawMarks(day.marks, in: square.insetBy(dx: cell * 0.03, dy: cell * 0.03), on: Theme.card)
                    }
                    if day.isToday {
                        context.stroke(Path(roundedRect: square.insetBy(dx: 0.5, dy: 0.5), cornerRadius: cell * 0.2), with: .color(Theme.text), lineWidth: 1)
                    }
                }
            }
            .aspectRatio(7.0 / 6.0, contentMode: .fit)
        }
        .padding(4)
        .background(isOpen ? AnyShapeStyle(Theme.key) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onTapGesture(coordinateSpace: .local) { at in
            guard !month.isEmpty else { return }
            let cell = Double(max(1, width - 8) / 7)
            // The name and the space under it are over the first week.
            open(month.nearest(column: Double(at.x - 4) / cell, row: Double(at.y - 8 - top) / cell))
        }
        .accessibilityElement()
        .accessibilityLabel(month.spoken)
        .accessibilityAddTraits(month.isEmpty ? [] : isOpen ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(month.isEmpty ? "" : "Opens its days")
        .accessibilityAction { if !month.isEmpty { open(month.days.first { !$0.marks.isEmpty }) } }
        .accessibilityIdentifier("year-month-\(month.id)")
    }
}

/// The month that was tapped, with days a finger can hit, and what was done on one.
private struct MonthDays: View {
    let month: TrainingYear.Month
    let weekdays: [String]
    @Binding var day: String?
    let open: (DeskPage) -> Void
    let close: () -> Void

    private var chosen: TrainingYear.Day? { month.days.first { $0.id == day } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(month.title).font(Words.strong).accessibilityAddTraits(.isHeader).accessibilityIdentifier("year-open-month")
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").foregroundStyle(Theme.textDim).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close \(month.title)")
            }
            weeks
            if let chosen {
                Divider()
                Text(chosen.title).font(Words.strong).accessibilityIdentifier("year-open-day")
                VStack(spacing: 0) {
                    ForEach(chosen.items) { item in
                        if item.id != chosen.items.first?.id { Divider() }
                        row(item)
                    }
                }
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
    }

    private var weeks: some View {
        let first = month.days.first?.column ?? 0
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(Array(weekdays.enumerated()), id: \.offset) { Text($0.element).font(Words.small).foregroundStyle(Theme.textDim).accessibilityHidden(true) }
            // Names of their own: a day's is its date.
            ForEach(Array(0..<first).map { "blank-\($0)" }, id: \.self) { _ in Color.clear.frame(height: 1) }
            ForEach(month.days) { cell($0) }
        }
    }

    @ViewBuilder private func cell(_ d: TrainingYear.Day) -> some View {
        let face = VStack(spacing: 2) {
            Text(d.number).lineLimit(1).minimumScaleFactor(0.6).font(d.isToday ? Words.smallStrong : Words.small).foregroundStyle(d.marks.isEmpty ? Theme.textDim : Theme.text)
            Canvas { context, size in
                context.drawMarks(d.marks, in: CGRect(x: (size.width - size.height) / 2, y: 0, width: size.height, height: size.height), on: d.id == day ? Theme.key : Theme.card)
            }
            .frame(height: 22)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(d.id == day ? AnyShapeStyle(Theme.key) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .overlay { if d.isToday { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.controlOutline, lineWidth: 1) } }
        .contentShape(Rectangle())
        if d.marks.isEmpty {
            face.accessibilityHidden(true)
        } else {
            Button { day = d.id } label: { face }
                .buttonStyle(.plain)
                .accessibilityLabel(d.spoken)
                .accessibilityAddTraits(d.id == day ? .isSelected : [])
                .accessibilityIdentifier("year-day-\(d.id)")
        }
    }

    private func row(_ item: TrainingYear.Item) -> some View {
        Button { open(item.page) } label: {
            HStack(spacing: 10) {
                KindMark(kind: item.kind)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.title).font(Words.plainStrong)
                    Text(item.facts).font(Words.note).foregroundStyle(Theme.textDim).monospacedDigit()
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityIdentifier("year-item-\(item.id)")
    }
}

// MARK: Numbers

private struct YearNumbers: View {
    let model: TrainingYear
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Two of them and a label have to fit the width of a phone.
    @ScaledMetric(relativeTo: .callout) private var column: CGFloat = 98

    var body: some View {
        CardFrame(title: "In numbers") {
            if !typeSize.isAccessibilitySize, let before = model.beforeHead {
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Text(model.head).frame(width: column, alignment: .trailing)
                    Text(before).frame(width: column, alignment: .trailing)
                }
                .font(Words.smallStrong)
                .foregroundStyle(Theme.textDim)
                .accessibilityHidden(true)
            }
            ForEach(model.blocks) { block in
                VStack(alignment: .leading, spacing: 6) {
                    if let kind = block.kind {
                        Divider()
                        HStack(spacing: 6) {
                            KindMark(kind: kind)
                            Text(kind.name).font(Words.plainStrong)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(block.rows) { row($0) }
                }
            }
            if let note = model.note { NoteText(note) }
        }
    }

    private func row(_ r: TrainingYear.Row) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if typeSize.isAccessibilitySize {
                Text(r.label).foregroundStyle(Theme.textDim)
                Text(r.value).font(Words.strong)
                if let was = r.before, let head = model.beforeHead { Text("\(head): \(was)").foregroundStyle(Theme.textDim) }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(r.label).frame(maxWidth: .infinity, alignment: .leading)
                    Text(r.value).font(Words.plainStrong).frame(width: model.beforeHead == nil ? nil : column, alignment: .trailing)
                    if model.beforeHead != nil { Text(r.before ?? "").foregroundStyle(Theme.textDim).frame(width: column, alignment: .trailing) }
                }
            }
            if let note = r.note { Text(note).font(Words.small).foregroundStyle(Theme.textDim) }
        }
        .font(Words.plain)
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(r))
        .accessibilityIdentifier("year-\(r.id)")
    }

    private func spoken(_ r: TrainingYear.Row) -> String {
        let was = r.before.flatMap { b in model.beforeHead.map { "\($0): \(b)" } }
        return ["\(r.label): \(r.value)", was, r.note].compactMap { $0 }.joined(separator: ". ")
    }
}

/// Every month's time, a column for each kind, all on one scale.
private struct YearMonths: View {
    let model: TrainingYear
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var name: CGFloat = 34
    @ScaledMetric(relativeTo: .subheadline) private var time: CGFloat = 78

    var body: some View {
        CardFrame(title: "Time by month") {
            VStack(alignment: .leading, spacing: 6) {
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: 6) {
                        Color.clear.frame(width: name, height: 1)
                        ForEach(model.kinds) { kind in
                            HStack(spacing: 4) {
                                KindMark(kind: kind)
                                Text(kind.word)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Text("Together").frame(width: time, alignment: .trailing)
                    }
                    .font(Words.small)
                    .foregroundStyle(Theme.textDim)
                    .accessibilityHidden(true)
                }
                ForEach(model.months.filter { !$0.isAhead }) { month in
                    row(month)
                        .font(Words.note)
                        .monospacedDigit()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(month.spoken)
                }
            }
            if let note = model.monthsNote { NoteText(note) }
        }
    }

    @ViewBuilder private func row(_ m: TrainingYear.Month) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(m.short) \(m.time)")
                HStack(spacing: 6) { bars(m) }
            }
        } else {
            HStack(spacing: 6) {
                Text(m.short).frame(width: name, alignment: .leading)
                bars(m)
                Text(m.time).foregroundStyle(m.isEmpty ? Theme.textDim : Theme.text).frame(width: time, alignment: .trailing)
            }
        }
    }

    private func bars(_ m: TrainingYear.Month) -> some View {
        ForEach(model.kinds) { kind in
            let share = m.bars.first { $0.kind == kind }?.share ?? 0
            // The line is where the bar begins, so an empty one is seen to be empty.
            Canvas { context, size in
                context.fill(Path(CGRect(x: 0, y: 0, width: 1, height: size.height)), with: .color(Theme.rule))
                guard share > 0 else { return }
                let bar = CGRect(x: 1, y: 2, width: max(2, (size.width - 1) * share), height: size.height - 4)
                context.fill(Path(bar), with: .color(ink(kind)))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 16)
        }
    }
}

private struct BestRow: View {
    let best: TrainingYear.Best
    let hasMark: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if hasMark { KindMark(kind: best.kind) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(best.title).font(Words.note).foregroundStyle(Theme.textDim)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) { figures }
                        VStack(alignment: .leading, spacing: 1) { figures }
                    }
                    Text(verbatim: best.detail).font(Words.note).foregroundStyle(Theme.textDim)
                }
                .monospacedDigit()
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(best.spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
        .accessibilityIdentifier("year-best-\(best.id)")
    }

    @ViewBuilder private var figures: some View {
        Text(best.value).font(Words.strong)
        if let before = best.before { Text(before).font(Words.note).foregroundStyle(Theme.textDim) }
    }
}
#endif
