// A run or ski day as one still picture (RoutePicture has its words, places and
// colours). Fixed sizes: it is the same whatever the phone's text size. The same
// words lie over the map while it is placed and in the picture that is sent.

import StrengthPresentation
import SwiftUI

extension PictureFrame {
    var size: CGSize { CGSize(width: Self.width, height: height) }
    var place: CGRect { CGRect(x: map.x, y: map.y, width: map.width, height: map.height) }
}

extension PictureChoice {
    var corner: CGFloat { layout == .plain ? 10 : layout == .poster ? 3 : 0 }
}

/// All of the picture but its map, 400 points wide, see-through where the map is.
struct PictureWords: View {
    let picture: RoutePicture
    let choice: PictureChoice
    /// Whose map it is; empty under a line alone.
    let credit: [String]

    private var frame: PictureFrame { picture.frame(choice) }
    private var ink: PictureInk { choice.ink(skis: picture.isSkiDay) }
    private var figures: [RoutePicture.Figure] { picture.shown(choice) }
    private var text: Color { Color(mapHex: ink.text) }
    private var dim: Color { Color(mapHex: ink.dim) }
    private var line: Color { Color(mapHex: ink.line) }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
            if choice.layout == .poster {
                Rectangle().stroke(text.opacity(0.35), lineWidth: 1)
                    .frame(width: frame.place.width, height: frame.place.height)
                    .offset(x: frame.place.minX, y: frame.place.maxY - frame.height)
            }
            if choice.layout != .map {
                if choice.layout.fills { shade }
                words
                    .padding(.horizontal, PictureFrame.margin)
                    .padding(.bottom, frame.under)
                    .frame(width: PictureFrame.width, alignment: choice.layout == .poster ? .center : .leading)
            }
            credits
        }
        .frame(width: PictureFrame.width, height: frame.height)
        .environment(\.dynamicTypeSize, .large)
    }

    /// Deep enough to read on before the first words begin.
    private var shade: some View {
        let paper = Color(mapHex: ink.paper)
        return LinearGradient(stops: [
            .init(color: paper.opacity(0), location: 0), .init(color: paper.opacity(0.55), location: 0.1), .init(color: paper.opacity(0.86), location: 0.19), .init(color: paper.opacity(0.94), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .frame(height: frame.foot + PictureFrame.shade)
    }

    @ViewBuilder private var words: some View {
        switch choice.layout {
        case .plain, .over:
            VStack(alignment: .leading, spacing: 0) {
                title(choice.layout == .plain ? 22 : 26, .bold)
                day.frame(height: 16).padding(.top, 2)
                Color.clear.frame(height: 8)
                rows(figures, .leading)
                band
            }
        case .large:
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        title(15, .bold).fixedSize()
                        if picture.day != nil { day.fixedSize() }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        title(15, .bold)
                        if picture.day != nil { day }
                    }
                }
                if let first = figures.first {
                    let parted = first.parted
                    (Text(parted.number).font(Typeface.fixed(78, .black)).tracking(-2) + Text(parted.unit.map { " \($0)" } ?? "").font(Typeface.fixed(30, .bold)))
                        .foregroundStyle(text)
                        .lineLimit(1).minimumScaleFactor(0.5).frame(height: 78, alignment: .leading)
                }
                rows(Array(figures.dropFirst()), .leading)
                band
            }
        case .poster:
            VStack(spacing: 0) {
                title(27, .black).padding(.top, 4)
                day.frame(height: 18).padding(.top, 3)
                Rectangle().fill(line).frame(width: 34, height: 2).padding(.vertical, 8)
                rows(figures, .center)
                band
            }
        case .map: EmptyView()
        }
    }

    private func title(_ size: CGFloat, _ weight: Font.Weight) -> some View {
        Text(picture.title).font(Typeface.fixed(size, weight)).foregroundStyle(text)
            .lineLimit(1).minimumScaleFactor(0.55)
    }

    private var day: some View {
        Text(picture.day ?? "").font(Typeface.fixed(11, .bold, isMono: true)).textCase(.uppercase).tracking(0.8).foregroundStyle(dim).lineLimit(1)
    }

    private func rows(_ all: [RoutePicture.Figure], _ side: HorizontalAlignment) -> some View {
        ForEach(Array(stride(from: 0, to: all.count, by: 3)), id: \.self) { from in
            let own = Array(all[from..<min(all.count, from + 3)])
            HStack(alignment: .top, spacing: 12) {
                ForEach(own) { figure in
                    VStack(alignment: side, spacing: 1) {
                        Text(figure.value).font(Typeface.fixed(frame.isLarger ? 28 : 19, .bold)).foregroundStyle(text).lineLimit(1).minimumScaleFactor(0.6)
                        Text(figure.label).font(Typeface.fixed(11)).foregroundStyle(dim).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: Alignment(horizontal: side, vertical: .top))
                }
                // A short last row stands under the first one's columns.
                if side == .leading { ForEach(own.count..<max(own.count, frame.isLarger ? 2 : 3), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) } }
            }
            .frame(height: frame.isLarger ? 56 : 46, alignment: .top)
        }
    }

    @ViewBuilder private var band: some View {
        switch picture.band(choice) {
        case .none: EmptyView()
        case .heights:
            Canvas { g, size in
                let points = picture.heights.enumerated().map { CGPoint(x: size.width * Double($0) / Double(max(1, picture.heights.count - 1)), y: size.height - 1.5 - $1 * (size.height - 4)) }
                let edge = Path { $0.addLines(points) }
                var land = edge
                land.addLine(to: CGPoint(x: size.width, y: size.height))
                land.addLine(to: CGPoint(x: 0, y: size.height))
                land.closeSubpath()
                g.fill(land, with: .color(line.opacity(0.28)))
                g.stroke(edge, with: .color(line), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            }
            .frame(height: 46).padding(.bottom, 12)
        case .splits:
            VStack(alignment: .leading, spacing: 2) {
                Canvas { g, size in
                    let all = picture.splits, wide = size.width / Double(all.count)
                    for (i, split) in all.enumerated() {
                        guard let fill = split.fill else { continue }
                        let high = size.height * (1 - 0.85 * fill), gap = min(3, wide * 0.25)
                        g.fill(Path(roundedRect: CGRect(x: Double(i) * wide + gap / 2, y: size.height - high, width: wide - gap, height: high), cornerRadius: min(2, wide / 4)),
                               with: .color(line.opacity(split.isFastest ? 1 : 0.5)))
                    }
                }
                .frame(height: 38)
                Text("Each \(picture.splitUnit), taller is faster").font(Typeface.fixed(8, least: 8)).foregroundStyle(dim).frame(height: 10)
            }
            .padding(.bottom, 8)
        }
    }

    private var credits: some View {
        Text(credit.joined(separator: " · ")).font(Typeface.fixed(5, least: 4)).foregroundStyle(choice.layout == .map ? Color.white : dim)
            .shadow(color: choice.layout == .map ? .black.opacity(0.7) : .clear, radius: 1)
            .lineLimit(2).padding(.horizontal, choice.layout == .poster ? 14 : PictureFrame.margin)
            .padding(.bottom, frame.under - 18)
            .frame(width: PictureFrame.width, alignment: choice.layout == .poster ? .center : .leading)
    }
}

/// The route by itself, where no map is wanted or there is none.
struct RouteInk: View {
    let route: RouteDrawing
    let choice: PictureChoice
    let hidesEnds: Bool
    let placed: LinePlacement
    /// Of the height, what is under words.
    let covered: Double
    /// Points on the screen for each point of the picture.
    var scale: CGFloat = 1

    var body: some View {
        let shown = route.pictured(choice.tint, hidesEnds: hidesEnds)
        let ink = choice.ink(skis: !route.legs.isEmpty), line = Color(mapHex: ink.line), isDark = choice.isDark
        Canvas { g, size in
            let all = shown.plain.flatMap { $0 }
            guard let west = all.map(\.x).min(), let east = all.map(\.x).max(), let north = all.map(\.y).min(), let south = all.map(\.y).max() else { return }
            let free = size.height * (1 - covered), room = 34 * scale
            let fit = min((size.width - room * 2) / max(1e-6, east - west), (free - room * 2) / max(1e-6, south - north))
            let c = cos(placed.turn), s = sin(placed.turn), k = fit * placed.zoom
            func at(_ p: RouteDrawing.Point) -> CGPoint {
                let x = (p.x - (west + east) / 2) * k, y = (p.y - (north + south) / 2) * k
                return CGPoint(x: size.width / 2 + (placed.x) * scale + x * c - y * s, y: free / 2 + (placed.y) * scale + x * s + y * c)
            }
            func path(_ line: [RouteDrawing.Point]) -> Path { Path { $0.addLines(line.map(at)) } }
            func stroke(_ line: [RouteDrawing.Point], _ colour: Color, _ wide: CGFloat, dash: [CGFloat] = []) {
                g.stroke(path(line), with: .color(colour), style: StrokeStyle(lineWidth: wide * scale, lineCap: dash.isEmpty ? .round : .butt, lineJoin: .round, dash: dash.map { $0 * scale }))
            }
            if shown.legs.isEmpty {
                shown.plain.forEach { stroke($0, line, 4) }
            } else {
                // Up in a lift is thin, climbed on foot is dashed, skied is solid.
                for leg in shown.legs { stroke(leg.line, line.opacity(leg.kind == .lift ? 0.55 : 1), leg.kind == .run ? 3.4 : 1.2, dash: leg.kind == .climb ? [6, 4] : []) }
            }
            shown.colours.forEach { stroke($0.line, Color(mapHex: $0.band.hex(dark: isDark)), 4) }
            if !hidesEnds, shown.legs.isEmpty, let first = shown.plain.first?.first, let last = shown.plain.last?.last {
                for (p, isFinish) in [(first, false), (last, true)] {
                    let m = at(p), r = 6 * scale, dot = Path(ellipseIn: CGRect(x: m.x - r, y: m.y - r, width: r * 2, height: r * 2))
                    g.fill(dot, with: .color(isFinish ? line : Color(mapHex: ink.paper)))
                    g.stroke(dot, with: .color(isFinish ? Color(mapHex: ink.paper) : line), lineWidth: 2 * scale)
                }
            }
        }
    }
}

/// The whole picture as it is sent.
struct RoutePictureView<Ground: View>: View {
    let picture: RoutePicture
    let choice: PictureChoice
    let credit: [String]
    @ViewBuilder let ground: () -> Ground

    var body: some View {
        let frame = picture.frame(choice)
        ZStack(alignment: .topLeading) {
            Color(mapHex: choice.ink(skis: picture.isSkiDay).paper)
            ground()
                .frame(width: frame.place.width, height: frame.place.height)
                .clipShape(RoundedRectangle(cornerRadius: choice.corner))
                .offset(x: frame.place.minX, y: frame.place.minY)
            PictureWords(picture: picture, choice: choice, credit: credit)
        }
        .frame(width: PictureFrame.width, height: frame.height)
    }
}
