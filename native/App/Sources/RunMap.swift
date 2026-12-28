// A run's route on the topo map when its region is on this phone, else the
// plain line and an offer to fetch the region. The map reads only files on this
// device: every address in its style is a file (ST-177, ST-179).

import CoreLocation
import MapLibre
import StrengthPresentation
import StrengthUI
import SwiftUI

struct RunMap: View {
    let asked: RouteMapRequest

    private var route: RouteDrawing { asked.route }
    private var picked: Int? { asked.picked }
    private var here: RouteDrawing.Point? { asked.at.wrappedValue.flatMap { asked.timeline?.place(at: $0) } }
    /// The older run beside this one.
    private var rival: RouteDrawing.Place? { asked.at.wrappedValue.flatMap { asked.timeline?.rivalPlace(at: $0) } }

    @State private var packs = MapPacks.shared
    @State private var open = false
    @State private var pictures = SkiPictures.shared
    /// The last picture that was ready, shown while the next one is made.
    @State private var last: SkiPicture?
    @AppStorage(SkiChoice.look) private var skiLook = PaintedLook.golden
    @AppStorage(SkiChoice.off) private var skiOff = SkiChoice.usuallyOff

    var body: some View {
        let region = packs.region(for: route)
        VStack(alignment: .leading, spacing: 8) {
            if let region, let folder = packs.folder(region) {
                map(folder, SkiSigns(region: region.skiSigns))
                    .fullScreenCover(isPresented: $open) { FullMap(route: route, folder: folder, region: region, picked: picked, timeline: asked.timeline, at: asked.at) }
                // An earlier version is showing: the new one is offered under it.
                if !region.isHere { MapOffer(region: region) }
            } else {
                RouteView(route: route, here: here, picked: picked).frame(maxWidth: .infinity).frame(height: 260)
                AreaOffer(route: route)
            }
            if let timeline = asked.timeline { PlayheadBar(timeline: timeline, at: asked.at, picked: picked) }
        }
        .task(id: "\(MapArea(around: route)?.id ?? "") \(route.legs.isEmpty)") { MapAreas.shared.want(route) }
    }

    /// Still on the page, so the page scrolls; a tap opens it to move around.
    private func map(_ folder: URL, _ signs: SkiSigns) -> some View {
        Button { open = true } label: {
            face(folder, signs)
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
        .accessibilityLabel(SkiGround.isPainted(route, folder) ? "Trail map of the resort with the day's runs" : "Route on the map, north at the top")
        .accessibilityHint("Opens the map")
        .accessibilityIdentifier("run-map")
        // Beside the button, not in it: the credits open too.
        .overlay(alignment: .bottomTrailing) { MapCredits(folder: folder) }
    }
}

extension RunMap {
    /// A ski day is on the resort's painted map.
    @ViewBuilder fileprivate func face(_ folder: URL, _ signs: SkiSigns) -> some View {
        let off = PaintedPart.read(skiOff), key = SkiPictures.key(route, folder, signs, skiLook, off)
        let state = SkiGround.isPainted(route, folder) ? pictures.shown(key, else: last) : SkiPictures.State.absent
        Group {
            switch state {
            case .ready(let picture):
                SkiPicturePreview(picture: picture, picked: picked, here: here)
                    .onChange(of: picture.key, initial: true) { last = picture }
            case .painting:
                ProgressView { Text("Painting the resort").font(Words.plain) }
                    .frame(maxWidth: .infinity).frame(height: 260)
                    .background(Theme.raised)
            default:
                TopoMap(route: route, here: here, rival: rival, folder: folder, signs: signs, moves: false, picked: picked)
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity).frame(height: 320)
            }
        }
        .task(id: key) {
            if SkiGround.isPainted(route, folder) { pictures.want(route, folder: folder, signs: signs, look: skiLook, off: off) }
        }
    }
}

struct FullMap: View {
    /// None when the map was opened by itself.
    let route: RouteDrawing?
    let folder: URL
    let region: MapRegion
    let picked: Int?
    let timeline: RouteTimeline?
    /// The page's playhead, moved when the map closes: the page behind need not follow every step.
    private let pageAt: Binding<Double?>

    @State private var at: Double?
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    @State private var choosing = false
    @State private var shows: MapGround
    @State private var tools: MapTools

    init(route: RouteDrawing?, folder: URL, region: MapRegion, picked: Int? = nil, timeline: RouteTimeline? = nil, at: Binding<Double?> = .constant(nil)) {
        self.route = route
        self.folder = folder
        self.region = region
        self.picked = picked
        self.timeline = timeline
        pageAt = at
        _at = State(initialValue: at.wrappedValue)
        _tools = State(initialValue: MapTools(region: region, skiDay: route?.legs.isEmpty == false))
        _shows = State(initialValue: route.map { SkiGround.isPainted($0, folder) } == true ? .painted : .flat)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                stage
                // Beside the map, never on it.
                if let timeline { panel(timeline) }
            }
            .background(Theme.paper)
            .onDisappear { pageAt.wrappedValue = at }
            .navigationTitle("Map")
            .toolbarBackground(Theme.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Remove map", systemImage: "trash") { removing = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("What the map shows", systemImage: "square.3.layers.3d") { choosing = true }
                        .accessibilityIdentifier("map-look")
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $choosing) {
                if shows == .painted {
                    SkiPictureSheet()
                } else {
                    MapLookSheet(ski: SkiGround.file(in: folder) != nil, solid: shows == .solid, skiDay: route?.legs.isEmpty == false)
                }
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

    private var here: RouteDrawing.Point? { at.flatMap { timeline?.place(at: $0) } }
    private var rival: RouteDrawing.Place? { at.flatMap { timeline?.rivalPlace(at: $0) } }
    /// One run brought out of the day has the map's whole attention.
    private var tints: [RouteTint] { picked == nil ? route?.tints ?? [] : [] }
    private var tint: RouteTint? { tints.first { $0.kind == tools.tint } }

    private var stage: some View {
        ground
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(edges: timeline == nil ? .bottom : [])
            .overlay(alignment: .topTrailing) {
                if let route { MapDimension(ground: $shows, painted: SkiGround.isPainted(route, folder)) }
            }
            .overlay(alignment: .bottomTrailing) {
                VStack(alignment: .trailing, spacing: 0) {
                    FilmChip()
                    if shows == .flat || !tints.isEmpty { MapControls(tools: tools, tints: tints, skis: timeline?.skis ?? false, ground: shows) }
                    MapCredits(folder: folder)
                }
            }
    }

    private func panel(_ timeline: RouteTimeline) -> some View {
        PlayheadBar(timeline: timeline, at: $at, picked: picked)
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s4)
            .background(Theme.paper)
            .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }

    @ViewBuilder private var ground: some View {
        if shows == .painted, let route {
            SkiPictureGround(route: route, folder: folder, signs: SkiSigns(region: region.skiSigns), picked: picked, here: here, tint: tint)
        } else if shows == .solid, let route {
            RunTerrain(route: route, folder: folder, tint: tint?.kind, here: here, rival: rival)
        } else {
            TopoMap(route: route, here: here, rival: rival, folder: folder, signs: SkiSigns(region: region.skiSigns), moves: true, tint: tint?.kind, picked: picked, tools: tools)
                .accessibilityIdentifier("full-map")
        }
    }
}

/// Under the plain line while its map is on its way, or when it could not come.
private struct AreaOffer: View {
    let route: RouteDrawing
    @State private var areas = MapAreas.shared

    var body: some View {
        switch areas.state(for: route) {
        case .making(let done):
            ProgressView(value: done) { Text("Getting the map").font(Words.plain) }
                .accessibilityIdentifier("map-coming")
        case .failed(let why): button("Get the map again", why)
        case .removed: button("Get the map", nil)
        case nil: EmptyView()
        }
    }

    private func button(_ title: LocalizedStringKey, _ why: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { areas.want(route, again: true) } label: {
                Label(title, systemImage: "arrow.down.circle").frame(minHeight: Theme.minTarget)
            }
            .accessibilityIdentifier("get-map")
            if let why { Text(why).font(Words.plain).foregroundStyle(Theme.textDim) }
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
                .font(Words.plain)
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
            Text(detail).font(Words.plain).foregroundStyle(Theme.textDim)
        }
    }
}

/// Always in sight: OpenStreetMap's licence asks for it. Where the map has
/// lifts and ski runs it names their source too, and opens the whole of it.
struct MapCredits: View {
    let folder: URL
    @State private var reading = false

    var body: some View {
        if SkiGround.file(in: folder) == nil {
            words("")
        } else {
            Button { reading = true } label: {
                words(" · \(SkiCredit.short)")
                    .frame(minHeight: Theme.minTarget, alignment: .bottom)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Says where the lifts and ski runs come from")
            .accessibilityIdentifier("map-credits")
            .sheet(isPresented: $reading) {
                NavigationStack {
                    ScrollView { SkiCreditView().frame(maxWidth: .infinity, alignment: .leading).padding(Theme.gutter) }
                        .background(Theme.paper)
                        .navigationTitle("Map credits")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { reading = false } } }
                }
                .presentationDetents([.medium])
            }
        }
    }

    private func words(_ more: String) -> some View {
        Text("© OpenStreetMap contributors · Protomaps · Mapterhorn" + more)
            .font(.system(size: 11))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Theme.raised.opacity(0.85), ignoresSafeAreaEdges: [])
    }
}

struct TopoMap: UIViewRepresentable {
    let route: RouteDrawing?
    let here: RouteDrawing.Point?
    var rival: RouteDrawing.Place?
    let folder: URL
    /// The trail signs of the region's ski runs.
    let signs: SkiSigns
    /// Whether a finger can move it.
    let moves: Bool
    /// The run painted by how steep it was.
    var tint: TintKind?
    /// The ski run brought out of the list.
    var picked: Int?
    /// The full map's; none on the run's page.
    var tools: MapTools?

    @Environment(\.colorScheme) private var scheme
    @AppStorage(MapChoice.look) private var look = MapLook.standard
    @AppStorage(MapChoice.off) private var runOff = ""
    @AppStorage(MapChoice.skiOff) private var skiOff = MapChoice.usualSkiOff

    /// A ski day has a choice of its own.
    private var off: String { route?.legs.isEmpty == false ? skiOff : runOff }
    private var dark: Bool { look.isDark(phone: scheme == .dark) }
    private var file: String { look.file(phone: scheme == .dark) }

    func makeUIView(context: Context) -> MapBox {
        MapBox(style: style, file: file, dark: dark, off: MapPart.read(off), moves: moves, route: route, folder: folder, signs: signs, tint: tint, picked: picked, tools: tools)
    }

    static func dismantleUIView(_ view: MapBox, coordinator: ()) { view.close() }

    func updateUIView(_ view: MapBox, context: Context) {
        view.wear(file: file, dark: dark, route: route, folder: folder, signs: signs) { style }
        view.show(off: MapPart.read(off))
        view.paint(tint: tint)
        view.bring(out: picked)
        if let route { view.mark(here.map(route.place), rival: rival) }
    }

    /// The shipped style with this phone's files and this run put into it.
    private var style: String {
        guard var json = Self.shipped(file: file, folder: folder), var sources = json["sources"] as? [String: Any] else { return Self.blank }
        if let route {
            func pair(_ p: RouteDrawing.Point) -> [Double] {
                let at = route.place(p)
                return [at.lon, at.lat]
            }
            // The colours lie over the plain line, which shows where nothing is known.
            let bands = route.tints.flatMap { tint in
                tint.lines.map { feature("LineString", $0.line.map(pair), ["tint": tint.kind.rawValue, "band": tint.bands[$0.band].id]) }
            }
            sources["route"] = collection([feature("MultiLineString", route.lines.map { $0.map(pair) })] + bands + SkiGround.legs(route))
            sources["km"] = collection(route.markers.map { feature("Point", pair($0.at), ["km": $0.km]) })
        }
        json["sources"] = sources
        if let layers = json["layers"] as? [[String: Any]] {
            json["layers"] = TintLayer.added(route?.tints ?? [], to: layers, dark: dark)
        }
        if let file = SkiGround.file(in: folder) { json = SkiStyle.withRegion(json, address: file.absoluteString, signs: signs) }
        if let route, !route.legs.isEmpty { json = SkiStyle.withDay(json) }
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return Self.blank }
        return String(decoding: data, as: UTF8.self)
    }

    /// The shipped style with this phone's files put into it, and no run.
    static func shipped(file: String, folder: URL) -> [String: Any]? {
        guard let resources = MapStore.resources,
              let text = try? String(contentsOf: resources.appendingPathComponent(file), encoding: .utf8)
        else { return nil }
        let base = address(folder), fonts = address(resources.appendingPathComponent("fonts", isDirectory: true))
        let placed = text.replacingOccurrences(of: "pmtiles://PACK/", with: "pmtiles://\(base)/")
            .replacingOccurrences(of: "FONTS/", with: "\(fonts)/")
        return (try? JSONSerialization.jsonObject(with: Data(placed.utf8))) as? [String: Any]
    }

    /// Never MapLibre's own default style, which is on the web.
    static let blank = #"{"version":8,"sources":{},"layers":[]}"#

    private static func address(_ url: URL) -> String {
        let s = url.absoluteString
        return s.hasSuffix("/") ? String(s.dropLast()) : s
    }

    private func feature(_ type: String, _ coordinates: Any, _ properties: [String: Any] = [:]) -> [String: Any] {
        ["type": "Feature", "properties": properties, "geometry": ["type": type, "coordinates": coordinates]]
    }

    private func collection(_ features: [[String: Any]]) -> [String: Any] {
        ["type": "geojson", "data": ["type": "FeatureCollection", "features": features]]
    }
}

/// The map view, framed once it has a size: on the run, else where the map was
/// last left, else on the whole region.
final class MapBox: UIView, MLNMapViewDelegate {
    let map: MLNMapView
    private var route: RouteDrawing?
    private var folder: URL
    private var signs: SkiSigns
    /// The style's file: another look, or the phone's own light and dark.
    private var file: String
    private var dark: Bool
    private var off: Set<MapPart>
    private var framed = false
    private var point: RouteDrawing.Place?
    private var rival: RouteDrawing.Place?
    private var tint: TintKind?
    private var picked: Int?
    private let tools: MapTools?

    init(style: String, file: String, dark: Bool, off: Set<MapPart>, moves: Bool, route: RouteDrawing?, folder: URL, signs: SkiSigns, tint: TintKind?, picked: Int?, tools: MapTools?) {
        map = MLNMapView(frame: .zero, styleJSON: style)
        self.file = file
        self.dark = dark
        self.off = off
        self.route = route
        self.folder = folder
        self.signs = signs
        self.tint = tint
        self.picked = picked
        self.tools = tools
        super.init(frame: .zero)
        tools?.map = map
        map.delegate = self
        map.isUserInteractionEnabled = moves
        map.logoView.isHidden = true
        // MapCredits says it, in sight at all times.
        map.attributionButton.isHidden = true
        map.maximumZoomLevel = 18.5
        // The phone's own dot, apart from the run's line and its marker.
        map.tintColor = .systemBlue
        addSubview(map)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    override func layoutSubviews() {
        super.layoutSubviews()
        map.frame = bounds
        if !framed { frameMap() }
    }

    private func frameMap() {
        guard bounds.width > 80, bounds.height > 80 else { return }
        framed = true
        // The map learns its size in its own layout; asked to frame anything
        // before that, it stays on the whole world.
        map.layoutIfNeeded()
        if route == nil, let left = tools?.leftAt() {
            map.setCenter(left.center, zoomLevel: left.zoom, animated: false)
            return
        }
        let box: MLNCoordinateBounds
        if let route { box = Self.box(route) } else if let tools { box = Self.box(tools.region) } else { return }
        map.setVisibleCoordinateBounds(box, edgePadding: UIEdgeInsets(top: 32, left: 32, bottom: 40, right: 32),
                                       animated: false, completionHandler: nil)
        // Debug builds only, so the walkthrough fails instead of photographing the world.
        assert(map.zoomLevel > 3, "the map did not open on its place")
    }

    private static func box(_ route: RouteDrawing) -> MLNCoordinateBounds {
        let (southWest, northEast) = route.corners
        return MLNCoordinateBounds(
            sw: CLLocationCoordinate2D(latitude: southWest.lat, longitude: southWest.lon),
            ne: CLLocationCoordinate2D(latitude: northEast.lat, longitude: northEast.lon))
    }

    private static func box(_ region: MapRegion) -> MLNCoordinateBounds {
        MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: region.bbox[1], longitude: region.bbox[0]),
                            ne: CLLocationCoordinate2D(latitude: region.bbox[3], longitude: region.bbox[2]))
    }

    /// The screen is gone.
    func close() {
        tools?.close(map, hasRun: route != nil, wasFramed: framed)
    }

    /// Draws again when the look, the map or the run's own line changed, and
    /// frames the run again only for a new line.
    func wear(file look: String, dark now: Bool, route line: RouteDrawing?, folder pack: URL, signs region: SkiSigns, _ style: () -> String) {
        let moved = line != route
        guard look != file || pack != folder || moved else { return }
        file = look
        dark = now
        route = line
        folder = pack
        signs = region
        map.styleJSON = style()
        if moved { frameMap() }
    }

    #if DEBUG
    /// The walkthrough fails on a map that cannot load, instead of
    /// photographing an empty one.
    func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: any Error) {
        if AppModel.isFixture { assertionFailure("the map did not load: \(error)") }
    }
    #endif

    func mark(_ place: RouteDrawing.Place?, rival other: RouteDrawing.Place?) {
        guard place != point || other != rival else { return }
        point = place
        rival = other
        if let style = map.style { draw(style) }
        guard let place, map.isUserInteractionEnabled, bounds.width > 160, bounds.height > 160 else { return }
        // Come close, the playhead takes the map along.
        let at = map.convert(CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon), toPointTo: map), room = bounds.insetBy(dx: 60, dy: 70)
        guard !room.contains(at) else { return }
        let by = CGPoint(x: at.x - min(room.maxX, max(room.minX, at.x)), y: at.y - min(room.maxY, max(room.minY, at.y)))
        map.setCenter(map.convert(CGPoint(x: bounds.midX + by.x, y: bounds.midY + by.y), toCoordinateFrom: map), animated: false)
    }

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        MapSymbols.add(to: style, dark: dark)
        SkiGround.addMarks(signs, to: style)
        SkiGround.bring(out: picked, of: route, in: style)
        addRival(style)
        draw(style)
        colour(style)
        showParts(style)
    }

    /// The older run's dot: hollow, under this one's.
    private func addRival(_ style: MLNStyle) {
        let source = MLNShapeSource(identifier: "rival", shape: nil, options: nil), layer = MLNCircleStyleLayer(identifier: "rival", source: source)
        layer.circleRadius = NSExpression(forConstantValue: 7)
        layer.circleColor = NSExpression(forConstantValue: UIColor.white)
        layer.circleStrokeColor = NSExpression(forConstantValue: UIColor(Theme.accent).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)))
        layer.circleStrokeWidth = NSExpression(forConstantValue: 4)
        style.addSource(source)
        if let mine = style.layer(withIdentifier: "here") { style.insertLayer(layer, below: mine) } else { style.addLayer(layer) }
    }

    /// The parts of the map someone turned off, or on again.
    func show(off now: Set<MapPart>) {
        guard now != off else { return }
        off = now
        if let style = map.style { showParts(style) }
    }

    private func showParts(_ style: MLNStyle) {
        guard let file = MapStore.resources?.appendingPathComponent(file), let data = try? Data(contentsOf: file),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let layers = json["layers"] as? [[String: Any]] else { return }
        // Skiing's own are only in the style where the region has them.
        for (id, shown) in MapPart.layers(layers + SkiStyle.layers, off: off) { style.layer(withIdentifier: id)?.isVisible = shown }
    }

    func paint(tint now: TintKind?) {
        guard now != tint else { return }
        tint = now
        if let style = map.style { colour(style) }
    }

    private func colour(_ style: MLNStyle) {
        for kind in TintKind.allCases {
            for id in TintLayer.ids(kind) { style.layer(withIdentifier: id)?.isVisible = kind == tint }
        }
    }

    func bring(out now: Int?) {
        guard now != picked else { return }
        picked = now
        if let style = map.style { SkiGround.bring(out: now, of: route, in: style) }
    }

    // MARK: the phone's position, only ever after a tap on the locate button

    func mapView(_ mapView: MLNMapView, didUpdate userLocation: MLNUserLocation?) {
        tools?.heard(userLocation?.location)
    }

    func mapView(_ mapView: MLNMapView, didChange mode: MLNUserTrackingMode, animated: Bool) {
        tools?.tracking(mode)
    }

    func mapView(_ mapView: MLNMapView, didFailToLocateUserWithError error: any Error) {
        // Not knowing yet is not a no: under trees it can take a while.
        if (error as? CLError)?.code == .denied { tools?.refused() }
    }

    func mapView(_ mapView: MLNMapView, didChangeLocationManagerAuthorization manager: any MLNLocationManager) {
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted { tools?.refused() }
    }

    private func draw(_ style: MLNStyle) {
        guard let source = style.source(withIdentifier: "here") as? MLNShapeSource else { return }
        source.shape = point.map(Self.dot)
        (style.source(withIdentifier: "rival") as? MLNShapeSource)?.shape = rival.map(Self.dot)
    }

    private static func dot(_ p: RouteDrawing.Place) -> MLNPointFeature {
        let mark = MLNPointFeature()
        mark.coordinate = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
        return mark
    }
}
