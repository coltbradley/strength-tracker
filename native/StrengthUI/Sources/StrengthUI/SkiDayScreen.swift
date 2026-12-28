// A ski day's page: how far down, the map, the day's heights, and every run and
// climb with the lifts quieter between them. Read-only; the words and numbers are decided in
// StrengthPresentation (SkiDay.swift), and names come only from the map on this
// device (SkiNames.swift).

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthStyle
import SwiftUI

/// The region's lifts and pistes around a route, when they are on this device.
public typealias SkiMapFinder = @MainActor @Sendable (RouteDrawing) -> SkiPack?

private struct SkiMapKey: EnvironmentKey {
    static let defaultValue: SkiMapFinder? = nil
}

extension EnvironmentValues {
    /// Set outside the navigation stack, like `routeMap`. Without it runs have no names.
    public var skiMap: SkiMapFinder? {
        get { self[SkiMapKey.self] }
        set { self[SkiMapKey.self] = newValue }
    }
}

struct SkiDayView: View {
    let model: ActivityDetailModel
    let day: SkiDay

    /// The moment under the finger on the heights, shared with the map.
    @State private var at: Double?
    @State private var picked: Int?
    @State private var places: [Int: SkiPlace] = [:]
    @State private var unread = false
    @Environment(\.routeMap) private var routeMap
    @Environment(\.skiMap) private var skiMap
    @Environment(\.screenColors) private var colors

    private static let map = "ski-map"

    var body: some View {
        ScrollViewReader { page in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ActivityHeader(model: model)
                    if !day.headlines.isEmpty {
                        VStack(alignment: .leading, spacing: 10) { ForEach(day.headlines) { HeadlineFact(fact: $0, id: $0.label == "Total climb" ? "ski-climb" : "ski-descent") } }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        if let route = model.route { ground(route) }
                        Text(model.routeCaption).font(Words.plain).foregroundStyle(Theme.textDim)
                    }
                    .id(Self.map)
                    if !day.facts.isEmpty { FactGrid(facts: day.facts) }
                    // The map's playhead shows the same heights.
                    if let profile = day.profile, routeMap == nil || model.timeline == nil { heights(profile) }
                    if !day.rows.isEmpty { list(page) }
                    ActivityNotes(notes: model.notes)
                }
                .padding(16)
                .frame(maxWidth: 900, alignment: .leading)
            }
        }
        .background { colors?.page.ignoresSafeArea() }
        .task(id: pack) { await name() }
    }

    // MARK: the map

    @ViewBuilder private func ground(_ route: RouteDrawing) -> some View {
        if let routeMap {
            routeMap(RouteMapRequest(route: route, at: $at, timeline: model.timeline?.named(day, places), picked: picked))
        } else {
            RouteView(route: route, here: at.flatMap(model.routePoint), picked: picked).frame(maxWidth: .infinity).frame(height: 260)
        }
        if let row = day.rows.first(where: { $0.id == picked }) {
            HStack {
                Text(row.title(places[row.id])).font(Words.plainStrong)
                Spacer()
                Button("Whole day") { picked = nil }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("ski-whole-day")
            }
        }
    }

    // MARK: the heights

    private func heights(_ profile: ChannelChart) -> some View {
        let span = day.rows.first { $0.id == picked }?.span
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Height through the day").font(Words.strong)
                Spacer()
                Text(at.flatMap { day.height(at: $0, of: model.chartEnd) } ?? "Drag to read")
                    .font(Words.plain.monospacedDigit()).foregroundStyle(Theme.textDim)
            }
            Text(profile.caption).font(Words.small).foregroundStyle(Theme.textDim)
            Chart {
                if let span {
                    RectangleMark(xStart: .value("Start", span.lowerBound), xEnd: .value("End", span.upperBound))
                        .foregroundStyle(Theme.textDim.opacity(0.25))
                }
                ForEach(profile.points) { p in
                    LineMark(x: .value("Time", p.t), y: .value(profile.title, DistanceUnit.current.high(p.value)), series: .value("Run", p.run))
                        .foregroundStyle(Theme.text)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                if let at { RuleMark(x: .value("Time", at)).foregroundStyle(Theme.textDim) }
            }
            .chartXScale(domain: 0...model.chartEnd)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let t = value.as(Double.self) { Text(EnduranceText.duration(t)) }
                    }
                }
            }
            .chartXSelection(value: $at)
            .frame(height: 150)
            .accessibilityLabel("Height through the day: \(profile.caption)")
        }
    }

    // MARK: the runs

    private func list(_ page: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(day.listTitle).font(Words.strong).padding(.bottom, 4)
            if unread {
                Text("The names of the runs could not be read from the map on this device.").font(Words.plain).foregroundStyle(Theme.textDim)
            }
            ForEach(day.rows) { row in
                if row.kind != .lift, row.isPlaced {
                    Button {
                        picked = picked == row.id ? nil : row.id
                        if picked != nil { withAnimation { page.scrollTo(Self.map, anchor: .top) } }
                    } label: {
                        SkiRowView(row: row, place: places[row.id], signs: pack?.signs ?? .words, picked: picked == row.id).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(row.spoken(places[row.id]))
                    .accessibilityHint("Shows it on the map")
                    .accessibilityAddTraits(picked == row.id ? .isSelected : [])
                    .accessibilityIdentifier("ski-row-\(row.id)")
                } else {
                    SkiRowView(row: row, place: places[row.id], signs: pack?.signs ?? .words, picked: false)
                        .accessibilityElement()
                        .accessibilityLabel(row.spoken(places[row.id]))
                        .accessibilityIdentifier("ski-row-\(row.id)")
                }
            }
            // The names and signs are the map's, so its credit is under them too.
            if !places.isEmpty { SkiCreditView().padding(.top, 8) }
        }
    }

    // MARK: the names

    private var pack: SkiPack? { model.route.flatMap { skiMap?($0) } }

    private func name() async {
        guard let route = model.route, let file = pack?.file else {
            places = [:]
            unread = false
            return
        }
        // Off the main actor: a long day is thousands of points.
        let work = Task.detached(priority: .userInitiated) { () -> [Int: SkiPlace]? in
            do {
                guard let map = try SkiMap(around: route, from: PMTiles(file: file)) else { return [:] }
                return SkiNames.places(route, on: map)
            } catch {
                return nil // said on the page, below
            }
        }
        let found = await work.value
        guard !Task.isCancelled else { return }
        places = found ?? [:]
        unread = found == nil
    }
}

/// The figure a page leads with.
struct HeadlineFact: View {
    let fact: Fact
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(fact.label).font(Words.plain).foregroundStyle(Theme.textDim)
            Text(fact.value).font(Words.figure).monospacedDigit()
            if let detail = fact.detail { Text(detail).font(Words.plain).foregroundStyle(Theme.textDim) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

/// Whose lifts and runs these are, with the pages their licence names.
public struct SkiCreditView: View {
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(SkiCredit.words).font(Words.small).foregroundStyle(Theme.textDim)
            ForEach(SkiCredit.links, id: \.url) { link in
                Link(link.title, destination: link.url).font(Words.plain).frame(minHeight: 44)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ski-credit")
    }
}

struct SkiRowView: View {
    let row: SkiRow
    let place: SkiPlace?
    let signs: SkiSigns
    let picked: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                if row.kind == .lift {
                    Image(systemName: "arrow.up").font(Words.small).foregroundStyle(Theme.textDim)
                } else if row.kind == .climb {
                    Image(systemName: "figure.hiking").font(Words.plain)
                } else if let sign = place?.difficulty.flatMap(signs.sign) {
                    SkiMark(sign: sign)
                }
            }
            .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                if row.kind == .lift {
                    Text(row.title(place)).font(Words.plain).foregroundStyle(Theme.textDim)
                } else {
                    Text(row.title(place)).font(Words.strong)
                    if let detail = row.detail(place, signs) { Text(detail).font(Words.plain).foregroundStyle(Theme.textDim) }
                }
            }
            .monospacedDigit()
            Spacer(minLength: 0)
            if picked { Image(systemName: "checkmark").accessibilityHidden(true) }
        }
        .frame(maxWidth: .infinity, minHeight: row.kind == .lift ? 32 : 52, alignment: .leading)
    }
}

/// The trail sign's shape in its colour, with a white edge so a black one shows in the dark.
public struct SkiMark: View {
    let sign: SkiSign
    var height: CGFloat = 15

    public init(sign: SkiSign, height: CGFloat = 15) {
        self.sign = sign
        self.height = height
    }

    public var body: some View {
        let shape = SkiMarkShape(sign: sign)
        shape.fill(Self.color(sign.hex))
            .overlay(shape.stroke(Self.color(SkiSign.edge), lineWidth: 1))
            .overlay {
                if sign.mark == .ring {
                    Circle().fill(Self.color(SkiSign.edge)).frame(width: height * SkiSign.dot, height: height * SkiSign.dot)
                }
            }
            .frame(width: height * sign.aspect, height: height)
            .accessibilityHidden(true)
    }

    private static func color(_ hex: String) -> Color {
        let c = SkiSign.colour(hex) ?? .zero
        return Color(.sRGB, red: c.x, green: c.y, blue: c.z, opacity: 1)
    }
}

struct SkiMarkShape: Shape {
    let sign: SkiSign

    func path(in rect: CGRect) -> Path {
        guard !sign.corners.isEmpty else { return Path(ellipseIn: rect) }
        return Path { p in
            for corners in sign.corners {
                p.addLines(corners.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
                p.closeSubpath()
            }
        }
    }
}
#endif
