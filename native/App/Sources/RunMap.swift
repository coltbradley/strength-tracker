// A run's route on the topo map when its region is on this phone, else the
// plain line and an offer to fetch the region. The map reads only files on this
// device: every address in its style is a file (ST-177, ST-179).

import MapLibre
import StrengthPresentation
import StrengthUI
import SwiftUI

struct RunMap: View {
    let route: RouteDrawing
    let here: RouteDrawing.Point?

    @State private var packs = MapPacks.shared
    @State private var open = false

    var body: some View {
        let (southWest, northEast) = route.corners
        let region = packs.region(south: southWest.lat, west: southWest.lon, north: northEast.lat, east: northEast.lon)
        VStack(alignment: .leading, spacing: 8) {
            if let region, let folder = packs.folder(region) {
                map(folder)
                    .fullScreenCover(isPresented: $open) { FullMap(route: route, folder: folder, region: region) }
                // An earlier version is showing: the new one is offered under it.
                MapOffer(region: region)
            } else {
                RouteView(route: route, here: here).frame(maxWidth: .infinity).frame(height: 260)
                if let region { MapOffer(region: region) }
            }
        }
    }

    /// Still on the page, so the page scrolls; a tap opens it to move around.
    private func map(_ folder: URL) -> some View {
        Button { open = true } label: {
            TopoMap(route: route, here: here, folder: folder, moves: false)
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity).frame(height: 320)
                .overlay(alignment: .bottomTrailing) { MapCredits() }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .padding(10)
                        .background(Theme.raised, in: Circle())
                        .foregroundStyle(Theme.text)
                        .padding(8)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Route on the map, north at the top")
        .accessibilityHint("Opens the map")
        .accessibilityIdentifier("run-map")
    }
}

struct FullMap: View {
    let route: RouteDrawing
    let folder: URL
    let region: MapRegion

    @Environment(\.dismiss) private var dismiss
    @State private var removing = false

    var body: some View {
        NavigationStack {
            TopoMap(route: route, here: nil, folder: folder, moves: true)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .bottomTrailing) { MapCredits() }
                .accessibilityIdentifier("full-map")
                .navigationTitle("Map")
                .toolbarBackground(Theme.paper, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Remove map", systemImage: "trash") { removing = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
                }
                .confirmationDialog("Remove the \(region.name) map from this phone?", isPresented: $removing, titleVisibility: .visible) {
                    Button("Remove map", role: .destructive) {
                        dismiss()
                        MapPacks.shared.remove(region)
                    }
                } message: {
                    Text("Your runs stay. The map can be downloaded again.")
                }
        }
    }
}

struct MapOffer: View {
    let region: MapRegion
    @State private var packs = MapPacks.shared

    var body: some View {
        switch packs.states[region.id] ?? .absent {
        case .absent:
            offer("Download the \(region.name) map", "\(size), over Wi-Fi. It then works without a connection.")
        case .failed(let why):
            offer("Download the map again", why)
        case .downloading(let done):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: done) { Text("Downloading the \(region.name) map over Wi-Fi") }
                HStack {
                    Text("\(Int(done * 100))% of \(size). You can close the app.").foregroundStyle(Theme.textDim)
                    Spacer()
                    Button("Cancel") { packs.cancel(region) }.frame(minHeight: Theme.minTarget)
                }
                .font(.callout)
            }
        case .ready:
            EmptyView()
        }
    }

    private var size: String { ByteCountFormatter.string(fromByteCount: region.bytes, countStyle: .file) }

    private func offer(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { packs.download(region) } label: {
                Label(title, systemImage: "arrow.down.circle").frame(minHeight: Theme.minTarget)
            }
            .accessibilityIdentifier("download-map")
            Text(detail).font(.callout).foregroundStyle(Theme.textDim)
        }
    }
}

/// Always in sight: OpenStreetMap's licence asks for it.
struct MapCredits: View {
    var body: some View {
        Text("© OpenStreetMap contributors · Protomaps · Mapterhorn")
            .font(.system(size: 11))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Theme.raised.opacity(0.85), ignoresSafeAreaEdges: [])
    }
}

struct TopoMap: UIViewRepresentable {
    let route: RouteDrawing
    let here: RouteDrawing.Point?
    let folder: URL
    /// Whether a finger can move it.
    let moves: Bool

    @Environment(\.colorScheme) private var scheme

    func makeUIView(context: Context) -> MapBox {
        MapBox(style: style, dark: scheme == .dark, moves: moves, route: route, folder: folder)
    }

    func updateUIView(_ view: MapBox, context: Context) {
        view.wear(dark: scheme == .dark, route: route, folder: folder) { style }
        view.mark(here.map(route.place))
    }

    /// The shipped style with this phone's files and this run put into it.
    private var style: String {
        guard let resources = MapStore.resources,
              let text = try? String(contentsOf: resources.appendingPathComponent(scheme == .dark ? "topo-dark.json" : "topo-light.json"), encoding: .utf8)
        else { return Self.blank }
        let base = address(folder), fonts = address(resources.appendingPathComponent("fonts", isDirectory: true))
        let placed = text.replacingOccurrences(of: "pmtiles://PACK/", with: "pmtiles://\(base)/")
            .replacingOccurrences(of: "FONTS/", with: "\(fonts)/")
        guard var json = (try? JSONSerialization.jsonObject(with: Data(placed.utf8))) as? [String: Any],
              var sources = json["sources"] as? [String: Any] else { return Self.blank }
        let lines = route.lines.map { $0.map(pair) }
        sources["route"] = collection([feature("MultiLineString", lines)])
        sources["km"] = collection(route.markers.map { feature("Point", pair($0.at), ["km": $0.km]) })
        json["sources"] = sources
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return Self.blank }
        return String(decoding: data, as: UTF8.self)
    }

    /// Never MapLibre's own default style, which is on the web.
    static let blank = #"{"version":8,"sources":{},"layers":[]}"#

    private func address(_ url: URL) -> String {
        let s = url.absoluteString
        return s.hasSuffix("/") ? String(s.dropLast()) : s
    }

    private func pair(_ p: RouteDrawing.Point) -> [Double] {
        let at = route.place(p)
        return [at.lon, at.lat]
    }

    private func feature(_ type: String, _ coordinates: Any, _ properties: [String: Any] = [:]) -> [String: Any] {
        ["type": "Feature", "properties": properties, "geometry": ["type": type, "coordinates": coordinates]]
    }

    private func collection(_ features: [[String: Any]]) -> [String: Any] {
        ["type": "geojson", "data": ["type": "FeatureCollection", "features": features]]
    }
}

/// The map view, framed on the run once it has a size.
final class MapBox: UIView, MLNMapViewDelegate {
    private let map: MLNMapView
    private var route: RouteDrawing
    private var folder: URL
    private var dark: Bool
    private var framed = false
    private var point: RouteDrawing.Place?

    init(style: String, dark: Bool, moves: Bool, route: RouteDrawing, folder: URL) {
        map = MLNMapView(frame: .zero, styleJSON: style)
        self.dark = dark
        self.route = route
        self.folder = folder
        super.init(frame: .zero)
        map.delegate = self
        map.isUserInteractionEnabled = moves
        map.logoView.isHidden = true
        // MapCredits says it, in sight at all times.
        map.attributionButton.isHidden = true
        map.maximumZoomLevel = 17
        addSubview(map)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    override func layoutSubviews() {
        super.layoutSubviews()
        map.frame = bounds
        if !framed { frameRun() }
    }

    private func frameRun() {
        guard bounds.width > 80, bounds.height > 80 else { return }
        framed = true
        // The map learns its size in its own layout; asked to frame anything
        // before that, it stays on the whole world.
        map.layoutIfNeeded()
        let (southWest, northEast) = route.corners
        let runBox = MLNCoordinateBounds(
            sw: CLLocationCoordinate2D(latitude: southWest.lat, longitude: southWest.lon),
            ne: CLLocationCoordinate2D(latitude: northEast.lat, longitude: northEast.lon))
        map.setVisibleCoordinateBounds(runBox, edgePadding: UIEdgeInsets(top: 32, left: 32, bottom: 40, right: 32),
                                       animated: false, completionHandler: nil)
        // Debug builds only, so the walkthrough fails instead of photographing the world.
        assert(map.zoomLevel > 3, "the map did not open on the run")
    }

    /// Draws again when the theme, the map or the run's own line changed, and
    /// frames the run again only for a new line.
    func wear(dark now: Bool, route line: RouteDrawing, folder pack: URL, _ style: () -> String) {
        let moved = line != route
        guard now != dark || pack != folder || moved else { return }
        dark = now
        route = line
        folder = pack
        map.styleJSON = style()
        if moved { frameRun() }
    }

    #if DEBUG
    /// The walkthrough fails on a map that cannot load, instead of
    /// photographing an empty one.
    func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: any Error) {
        if AppModel.isFixture { assertionFailure("the map did not load: \(error)") }
    }
    #endif

    func mark(_ place: RouteDrawing.Place?) {
        guard place != point else { return }
        point = place
        if let style = map.style { draw(style) }
    }

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        MapSymbols.add(to: style, dark: dark)
        draw(style)
    }

    private func draw(_ style: MLNStyle) {
        guard let source = style.source(withIdentifier: "here") as? MLNShapeSource else { return }
        source.shape = point.map { p in
            let mark = MLNPointFeature()
            mark.coordinate = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
            return mark
        }
    }
}
