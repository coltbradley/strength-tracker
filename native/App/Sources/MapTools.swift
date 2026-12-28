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
    /// The playhead put away, the other controls not; remembered on this phone.
    var playheadIsAway = UserDefaults.standard.bool(forKey: MapChoice.playheadIsAway) {
        didSet { UserDefaults.standard.set(playheadIsAway, forKey: MapChoice.playheadIsAway) }
    }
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
    /// Beside the map's middle, not across all of a sideways one.
    var isSideways = false
    /// Brings the playhead back; none while it is there.
    var bringPlayhead: (() -> Void)?

    /// Only the flat map has a dot for the phone.
    private var locates: Bool { ground == .flat }
    private var shown: RouteTint? { tints.first { $0.kind == tools.tint } }

    var body: some View {
        VStack(alignment: .trailing, spacing: Tokens.s4) {
            if locates, let note = tools.note { MapNote(note: note) }
            HStack(alignment: .bottom) {
                if !tints.isEmpty { colour }
                if let bringPlayhead { playhead(bringPlayhead) }
                Spacer(minLength: 0)
                if locates { locate }
            }
            if let shown { TintLegend(tint: shown, ground: ground, font: Typeface.map(12)).frame(maxWidth: isSideways ? 420 : .infinity) }
        }
        .padding(Theme.gutter)
    }

    private func playhead(_ bring: @escaping () -> Void) -> some View {
        Button(action: bring) {
            Label("Playhead", systemImage: "chevron.up")
                .font(Typeface.map(16, .bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, Tokens.s8)
                .frame(minHeight: Theme.minTarget)
                .foregroundStyle(Theme.text)
                .background(Theme.raised, in: Capsule())
                .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show the playhead")
        .accessibilityIdentifier("playhead-show")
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
                .font(Typeface.map(16, .bold))
                .lineLimit(1).minimumScaleFactor(0.7)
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
                    Image(systemName: tools.locating == .following ? "location.fill" : "location").font(.system(size: 17))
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
        .font(Typeface.map(15))
        .foregroundStyle(Theme.text)
        .frame(maxWidth: 420, alignment: .leading)
        .cardStyle()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map-note")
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
        let here = packs.regions.filter { packs.folder($0) != nil } + areas.regions
        if !packs.regions.isEmpty || !here.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.s4) {
                // One row however many places there are.
                if here.count == 1 {
                    Button { open = here[0] } label: { row(here[0].name) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("open-map")
                } else if !here.isEmpty {
                    Menu {
                        ForEach(Array(here.enumerated()), id: \.element.id) { i, region in
                            Button(Self.name(i, here)) { open = region }
                        }
                    } label: { row("\(here[0].name) and \(here.count - 1) more") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("open-map")
                }
                ForEach(packs.regions) { MapOffer(region: $0) }
            }
            // A list's row gives its tap to any button without a style of its own.
            .buttonStyle(.borderless)
            .fullScreenCover(item: $open) { region in
                if let folder = packs.folder(region) { AllRunsMap(reads: reads, timeZone: timeZone, folder: folder, region: region) }
            }
        }
    }

    /// Two maps of one town are told apart by a number.
    private static func name(_ i: Int, _ all: [MapRegion]) -> String {
        let before = all[..<i].filter { $0.name == all[i].name }.count
        return before == 0 ? all[i].name : "\(all[i].name) \(before + 1)"
    }

    private func row(_ place: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Label("Everywhere you’ve run", systemImage: "map").font(Typeface.sans(17, .bold))
                Text(place).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
        }
        .foregroundStyle(Theme.text)
        .frame(minHeight: Theme.minTarget)
        .cardStyle()
        .contentShape(Rectangle())
    }
}

// MARK: - How it looks

/// Half the screen, so the map changes in sight.
struct MapLookSheet: View {
    let ski: Bool
    var solid = false
    var skiDay = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { MapLookChoices(ski: ski, solid: solid, skiDay: skiDay).padding(Theme.gutter) }
                .accessibilityIdentifier("map-look-sheet")
                .background(Theme.paper)
                .navigationTitle("Map look")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }
}
