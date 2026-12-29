// How the maps look: what the route's colours mean, and the look and parts to
// pick. Shared with the Mac app.

import StrengthPresentation
import StrengthStyle
import SwiftUI

/// What the colours mean, in the order of their steps. In a row while the
/// words fit, one under the other when the type is large.
struct TintLegend: View {
    let tint: RouteTint
    let ground: MapGround
    var font = Typeface.sans(12, relativeTo: .caption)
    @Environment(\.colorScheme) private var scheme
    @AppStorage(MapChoice.look) private var look = MapLook.standard

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Tokens.s4) {
                    ForEach(tint.bands) { band in
                        VStack(alignment: .leading, spacing: 2) {
                            swatch(band).frame(height: 6)
                            if let label = band.label { Text(label).fontWeight(.semibold) }
                            Text(band.range).foregroundStyle(Theme.textDim)
                        }
                        .fixedSize()
                        .accessibilityElement(children: .combine)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(tint.bands) { band in
                        HStack(spacing: Tokens.s4) {
                            swatch(band).frame(width: 28, height: 6)
                            if let label = band.label { Text(label).fontWeight(.semibold) }
                            Text(band.range).foregroundStyle(Theme.textDim)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            ForEach(tint.notes, id: \.self) { Text($0).foregroundStyle(Theme.textDim) }
        }
        .font(font)
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tint-legend")
    }

    /// As the lines themselves: the painted map is bright in both its styles.
    private var isDark: Bool {
        switch ground {
        case .painted: false
        case .flat: look.isDark(phone: scheme == .dark)
        case .solid: SceneLook.gradesAreDark(look)
        }
    }

    private func swatch(_ band: TintBand) -> some View {
        Capsule().fill(Color(mapHex: band.hex(dark: isDark)))
    }
}

extension Color {
    /// "#0a2a66", as the map's style writes a colour.
    init(mapHex: String) {
        let v = Int(mapHex.dropFirst(), radix: 16) ?? 0
        self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, opacity: 1)
    }
}

/// The look and the parts turned off, kept on this phone and used by every map.
enum MapChoice {
    static let look = "map-look", off = "map-parts-off"
    static let tint = "map-tint", skiTint = "map-tint-ski"
    /// The open map's playhead was put away.
    static let playheadIsAway = "map-playhead-away"
    /// A ski day's own, and what it starts from.
    static let skiOff = "map-parts-off-ski", usualSkiOff = MapPart.write(MapPart.usuallyOff(skiDay: true))
}

/// Pick a look; turn the parts of the map on and off.
struct MapLookChoices: View {
    /// The region has a ski file.
    let ski: Bool
    /// The 3D view is open.
    var solid = false
    /// Ski days keep their own switches.
    var skiDay = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage(MapChoice.look) private var look = MapLook.standard
    @AppStorage(MapChoice.off) private var runOff = ""
    @AppStorage(MapChoice.skiOff) private var skiOff = MapChoice.usualSkiOff

    private var off: String { skiDay ? skiOff : runOff }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s8) {
            // Three beside each other keep their names whole.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.s8), count: type.isAccessibilitySize ? 1 : 3), spacing: Tokens.s8) {
                ForEach(MapLook.allCases) { card($0) }
            }
            if let note = look.note {
                Text(note).font(Typeface.sans(13, relativeTo: .footnote)).foregroundStyle(Theme.textDim)
                    .accessibilityIdentifier("map-look-note")
            }
            VStack(spacing: 0) {
                ForEach(MapPart.offered(ski: ski, solid: solid, look: look)) { part in
                    Toggle(part.label, isOn: shown(part))
                        .frame(minHeight: Theme.minTarget)
                        .accessibilityIdentifier("map-part-\(part.rawValue)")
                }
            }
            .cardStyle()
            Text(skiDay ? "Remembered for your ski days. Runs have their own." : "Remembered on this \(MapHome.device).")
                .font(Typeface.sans(13, relativeTo: .footnote)).foregroundStyle(Theme.textDim)
        }
        .font(Typeface.sans(16))
        .foregroundStyle(Theme.text)
    }

    private func shown(_ part: MapPart) -> Binding<Bool> {
        Binding(get: { !MapPart.read(off).contains(part) }, set: { on in
            var now = MapPart.read(off)
            if on { now.remove(part) } else { now.insert(part) }
            if skiDay { skiOff = MapPart.write(now) } else { runOff = MapPart.write(now) }
        })
    }

    private func card(_ choice: MapLook) -> some View {
        Button { look = choice } label: {
            VStack(alignment: .leading, spacing: Tokens.s4) {
                picture(choice).frame(height: 48).clipShape(RoundedRectangle(cornerRadius: 6))
                Text(choice.label).fontWeight(look == choice ? .bold : .regular)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(Tokens.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(look == choice ? Theme.accent : Theme.rule, lineWidth: look == choice ? 3 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.label)
        .accessibilityAddTraits(look == choice ? .isSelected : [])
        .accessibilityIdentifier("map-look-\(choice.rawValue)")
    }

    /// A hill, a trail and a run in the look's own colours.
    private func picture(_ choice: MapLook) -> some View {
        let c = choice.swatch(phone: scheme == .dark, solid: solid)
        return Canvas { g, size in
            func line(_ points: [(Double, Double)]) -> Path {
                Path { p in p.addLines(points.map { CGPoint(x: $0.0 * size.width, y: $0.1 * size.height) }) }
            }
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(mapHex: c.land)))
            g.fill(line([(0, 1), (0.35, 0.3), (0.55, 0.65), (0.75, 0.4), (1, 1)]), with: .color(Color(mapHex: c.hill)))
            g.stroke(line([(0, 0.6), (0.3, 0.75), (0.6, 0.5), (1, 0.7)]), with: .color(Color(mapHex: c.trail)), lineWidth: 2)
            g.stroke(line([(0.05, 0.9), (0.35, 0.5), (0.65, 0.8), (0.95, 0.25)]), with: .color(Color(mapHex: c.route)),
                     style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
