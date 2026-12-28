// What the full map can do besides draw: show how steep the run was, say where
// the phone is, and open without a run (ST-179).
//
// The phone's position is read only to draw the dot and to follow it. It is
// never stored, logged, sent or put in an error report, and reading it stops
// when the map closes or the app leaves the screen.

import CoreLocation
import MapLibre
import Observation
import StrengthPresentation
import SwiftUI

@MainActor @Observable
final class MapTools {
    enum Locating { case off, finding, following, shown }
    enum Note { case denied, outside }

    let region: MapRegion
    /// What the route is coloured by, remembered on this phone; ski days keep their own.
    var tint: TintKind? { didSet { UserDefaults.standard.set(tint?.rawValue, forKey: tintKey) } }
    private let tintKey: String
    private(set) var locating = Locating.off
    private(set) var note: Note?

    /// The view on screen; MapBox sets it.
    @ObservationIgnored weak var map: MLNMapView?
    /// The map was moved to the phone's position, so where it is left would
    /// say where the phone was.
    @ObservationIgnored private var wentToPhone = false

    init(region: MapRegion, skiDay: Bool = false) {
        self.region = region
        tintKey = skiDay ? MapChoice.skiTint : MapChoice.tint
        tint = UserDefaults.standard.string(forKey: tintKey).flatMap(TintKind.init)
    }

    // MARK: where the phone is

    /// Asks for permission the first time only; MapLibre does the asking.
    func locate() {
        guard let map else { return }
        note = nil
        switch CLLocationManager().authorizationStatus {
        case .denied, .restricted:
            stop()
            note = .denied
            return
        default: break
        }
        switch locating {
        case .following, .finding: stop()
        case .shown: follow()
        case .off:
            locating = .finding
            map.showsUserLocation = true
            map.showsUserHeadingIndicator = true
        }
    }

    private func follow() {
        locating = .following
        wentToPhone = true
        map?.setUserTrackingMode(.follow, animated: true, completionHandler: nil)
    }

    private func stop() {
        locating = .off
        // Not from inside MapLibre's own report of a position.
        Task { @MainActor [weak self] in
            guard let self, self.locating == .off else { return }
            self.silence()
        }
    }

    private func silence() {
        // Before the dot: turning this on turns the dot on.
        map?.showsUserHeadingIndicator = false
        map?.showsUserLocation = false
    }

    /// MapLibre has a position, or turned the phone's heading.
    func heard(_ at: CLLocation?) {
        guard locating != .off, let place = at?.coordinate, CLLocationCoordinate2DIsValid(place) else { return }
        guard region.holds(south: place.latitude, west: place.longitude, north: place.latitude, east: place.longitude) else {
            // There is no map there to move to.
            stop()
            note = .outside
            return
        }
        if locating == .finding { follow() }
    }

    /// A finger moved the map: the dot stays and the map no longer follows it.
    func tracking(_ mode: MLNUserTrackingMode) {
        if mode == .none, locating == .following { locating = .shown }
    }

    func refused() {
        guard locating != .off else { return }
        stop()
        note = .denied
    }

    // MARK: the map without a run

    private static let keyPrefix = "map-left-at"
    private var key: String { "\(Self.keyPrefix)-\(region.id)" }

    /// Where the map was left on this phone: latitude, longitude and zoom.
    func leftAt() -> (center: CLLocationCoordinate2D, zoom: Double)? {
        guard let v = UserDefaults.standard.array(forKey: key) as? [Double], v.count == 3,
              region.holds(south: v[0], west: v[1], north: v[0], east: v[1]) else { return nil }
        return (CLLocationCoordinate2D(latitude: v[0], longitude: v[1]), v[2])
    }

    /// The map is closing. A run's own map leaves no trace.
    func close(_ map: MLNMapView, hasRun: Bool, wasFramed: Bool) {
        if wasFramed, !hasRun, !wentToPhone {
            let c = map.centerCoordinate
            UserDefaults.standard.set([c.latitude, c.longitude, map.zoomLevel], forKey: key)
        }
        locating = .off
        silence()
    }

    /// Sign-out: the next person starts from the whole region.
    static func forget() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(keyPrefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

// MARK: - On the map

/// The controls over the full map, at its bottom edge above the credits.
struct MapControls: View {
    let tools: MapTools
    /// The ways this route can be coloured.
    let tints: [RouteTint]
    let skis: Bool
    var ground = MapGround.flat

    /// Only the flat map has a dot for the phone.
    private var locates: Bool { ground == .flat }
    private var shown: RouteTint? { tints.first { $0.kind == tools.tint } }

    var body: some View {
        VStack(alignment: .trailing, spacing: Tokens.s4) {
            if locates, let note = tools.note { MapNote(note: note) }
            HStack(alignment: .bottom) {
                if !tints.isEmpty { colour }
                Spacer(minLength: 0)
                if locates { locate }
            }
            if let shown { TintLegend(tint: shown, ground: ground) }
        }
        .padding(Theme.gutter)
    }

    private var colour: some View {
        @Bindable var tools = tools
        return Menu {
            Picker("Colour the route by", selection: $tools.tint) {
                Text("One colour").tag(TintKind?.none)
                ForEach(tints) { Text($0.kind.label(skis: skis)).tag(Optional($0.kind)) }
            }
        } label: {
            Label(shown?.kind.label(skis: skis) ?? "Colour", systemImage: "paintpalette")
                .font(Typeface.sans(16, .bold))
                .padding(.horizontal, Tokens.s8)
                .frame(minHeight: Theme.minTarget)
                .foregroundStyle(shown == nil ? Theme.text : Theme.onAccent)
                .background(shown == nil ? Theme.raised : Theme.accent, in: Capsule())
                .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
        }
        .accessibilityLabel("Colour the route by")
        .accessibilityValue(shown?.kind.label(skis: skis) ?? "One colour")
        .accessibilityIdentifier("map-tint")
    }

    private var locate: some View {
        Button { tools.locate() } label: {
            Group {
                if tools.locating == .finding {
                    ProgressView()
                } else {
                    Image(systemName: tools.locating == .following ? "location.fill" : "location")
                }
            }
            .frame(width: Theme.minTarget, height: Theme.minTarget)
            .foregroundStyle(tools.locating == .following ? Theme.onAccent : Theme.text)
            .background(tools.locating == .following ? Theme.accent : Theme.raised, in: Circle())
            .overlay(Circle().stroke(Theme.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locateLabel)
        .accessibilityIdentifier("map-locate")
    }

    private var locateLabel: String {
        switch tools.locating {
        case .off: "Show where I am"
        case .finding: "Finding where you are. Stop"
        case .following: "Hide where I am"
        case .shown: "Go to where I am"
        }
    }
}

/// Why there is no dot, in a sentence.
struct MapNote: View {
    let note: MapTools.Note
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch note {
            case .denied:
                Text("The map cannot show where you are, because location is off for this app.")
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(LinkButtonStyle())
            case .outside:
                Text("You are outside this map, so there is nothing here to show around you.")
            }
        }
        .font(Typeface.sans(15))
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map-note")
    }
}

/// What the colours mean, in the order of their steps. In a row while the
/// words fit, one under the other when the type is large.
struct TintLegend: View {
    let tint: RouteTint
    let ground: MapGround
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
        .font(Typeface.sans(12, relativeTo: .caption))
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

/// The coloured route as features and layers of the map's style, two for each way to colour it.
enum TintLayer {
    static func ids(_ kind: TintKind) -> [String] { ["route-\(kind.rawValue)-edge", "route-\(kind.rawValue)"] }

    /// The style's layers with the colours and their edges right over the plain route, none of them in sight yet.
    static func added(_ tints: [RouteTint], to layers: [[String: Any]], dark: Bool) -> [[String: Any]] {
        guard let at = layers.firstIndex(where: { $0["id"] as? String == "route" }) else { return layers }
        var out = layers
        out.insert(contentsOf: tints.flatMap { pair($0, like: layers[at], dark: dark) }, at: at + 1)
        return out
    }

    private static func pair(_ tint: RouteTint, like route: [String: Any], dark: Bool) -> [[String: Any]] {
        var layer = route, paint = layer["paint"] as? [String: Any] ?? [:], layout = layer["layout"] as? [String: Any] ?? [:]
        var color: [Any] = ["match", ["get", "band"]]
        for band in tint.bands { color += [band.id, band.hex(dark: dark)] as [Any] }
        color.append(tint.bands[0].hex(dark: dark)) // never used: the filter wants a band
        paint["line-color"] = color
        // A little wider than the plain line, which a look may make thicker.
        let width = paint["line-width"] as? Double ?? 4
        paint["line-width"] = width + 1
        layout["visibility"] = "none"
        layer["id"] = ids(tint.kind)[1]
        layer["filter"] = ["==", ["get", "tint"], tint.kind.rawValue] as [Any]
        layer["paint"] = paint
        layer["layout"] = layout
        var under = layer
        under["id"] = ids(tint.kind)[0]
        paint["line-color"] = GradeBand.edge(dark: dark)
        paint["line-width"] = width + 4
        under["paint"] = paint
        return [under, layer]
    }
}

// MARK: - Without a run

/// The way to the map of every run from the Endurance list: each region on this
/// phone, or the offer to download it. Nothing when no region is listed.
struct MapRows: View {
    let reads: RunReads.Source
    let timeZone: TimeZone
    @State private var packs = MapPacks.shared
    @State private var areas = MapAreas.shared
    @State private var open: MapRegion?

    var body: some View {
        // Every map made around a run would be a long list; the last used are enough.
        let here = Array(areas.regions.prefix(4))
        if !packs.regions.isEmpty || !here.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.s4) {
                ForEach(packs.regions) { region in
                    if packs.folder(region) != nil { row(region) }
                    MapOffer(region: region)
                }
                ForEach(here) { row($0) }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s4)
            .fullScreenCover(item: $open) { region in
                if let folder = packs.folder(region) { AllRunsMap(reads: reads, timeZone: timeZone, folder: folder, region: region) }
            }
        }
    }

    private func row(_ region: MapRegion) -> some View {
        Button { open = region } label: {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    Label("Everywhere you’ve run", systemImage: "map").font(Typeface.sans(17, .bold))
                    Text(region.name).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .foregroundStyle(Theme.text)
            .frame(minHeight: Theme.minTarget)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("open-map")
    }
}

// MARK: - How it looks

/// The look and the parts turned off, kept on this phone and used by every map.
enum MapChoice {
    static let look = "map-look", off = "map-parts-off"
    static let tint = "map-tint", skiTint = "map-tint-ski"
    /// A ski day's own, and what it starts from.
    static let skiOff = "map-parts-off-ski", usualSkiOff = MapPart.write(MapPart.usuallyOff(skiDay: true))
}

/// Pick a look; turn the parts of the map on and off. Half the screen, so the
/// map changes in sight.
struct MapLookSheet: View {
    /// The region has a ski file.
    let ski: Bool
    /// The 3D view is open.
    var solid = false
    /// Ski days keep their own switches.
    var skiDay = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage(MapChoice.look) private var look = MapLook.standard
    @AppStorage(MapChoice.off) private var runOff = ""
    @AppStorage(MapChoice.skiOff) private var skiOff = MapChoice.usualSkiOff

    private var off: String { skiDay ? skiOff : runOff }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Tokens.s8)) : AnyLayout(HStackLayout(spacing: Tokens.s8))
                    row { ForEach(MapLook.allCases) { card($0) } }
                    if let note = look.note {
                        Text(note).font(Typeface.sans(13, relativeTo: .footnote)).foregroundStyle(Theme.textDim)
                            .accessibilityIdentifier("map-look-note")
                    }
                    VStack(spacing: 0) {
                        ForEach(MapPart.offered(ski: ski, solid: solid)) { part in
                            Toggle(part.label, isOn: shown(part))
                                .frame(minHeight: Theme.minTarget)
                                .accessibilityIdentifier("map-part-\(part.rawValue)")
                        }
                    }
                    .cardStyle()
                    Text(skiDay ? "Remembered for your ski days. Runs have their own." : "Remembered on this phone.")
                        .font(Typeface.sans(13, relativeTo: .footnote)).foregroundStyle(Theme.textDim)
                }
                .font(Typeface.sans(16))
                .foregroundStyle(Theme.text)
                .padding(Theme.gutter)
            }
            .accessibilityIdentifier("map-look-sheet")
            .background(Theme.paper)
            .navigationTitle("Map look")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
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
        let c = choice.swatch(phone: scheme == .dark)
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
