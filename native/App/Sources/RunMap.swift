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
    private var pass: RoutePass? { asked.at.wrappedValue.flatMap { asked.timeline?.pass(at: $0) } }
    /// The older run beside this one.
    private var rival: RouteDrawing.Place? { asked.at.wrappedValue.flatMap { asked.timeline?.rivalPlace(at: $0) } }

    @State private var packs = MapPacks.shared
    @State private var open = false
    @State private var pictures = SkiPictures.shared
    /// The last picture that was ready, shown while the next one is made.
    @State private var last: SkiPicture?
    @AppStorage(SkiChoice.look) private var skiLook = PaintedLook.golden
    @AppStorage(SkiChoice.off) private var skiOff = SkiChoice.usuallyOff

    @ViewBuilder private func shares(_ folder: URL) -> some View {
        FilmHere(route: route, folder: folder)
        PictureHere(route: route, folder: folder)
    }

    var body: some View {
        let region = packs.region(for: route)
        VStack(alignment: .leading, spacing: 8) {
            if let region, let folder = packs.folder(region) {
                map(folder, SkiSigns(region: region.skiSigns))
                    .fullScreenCover(isPresented: $open) { FullMap(route: route, folder: folder, region: region, picked: picked, timeline: asked.timeline, at: asked.at) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Tokens.s8) { shares(folder) }
                    VStack(alignment: .leading, spacing: 0) { shares(folder) }
                }
                // An earlier version is showing: the new one is offered under it.
                if !region.isHere { MapOffer(region: region) }
            } else {
                RouteView(route: route, here: here, picked: picked).frame(maxWidth: .infinity).frame(height: 260)
                PictureHere(route: route, folder: nil)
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
        .keepsMap(folder)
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
                TopoMap(route: route, here: here, rival: rival, pass: pass, folder: folder, signs: signs, moves: false, picked: picked)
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
    @State private var choosing = false
    @State private var shows: MapGround
    @State private var tools: MapTools
    @State private var cover = MapCover()
    @State private var terrain = TerrainAsks()
    @AppStorage(MapChoice.look) private var look = MapLook.standard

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
        OpenMap(title: "Map", cover: $cover, footIsAway: playheadIsAway, close: { dismiss() }) {
            ground
        } marks: { isSideways in
            marks(isSideways)
        } foot: { isSideways in
            if let timeline { panel(timeline, isSideways) }
        } more: {
            menu
        }
        .keepsMap(folder)
        .makesFilms(of: route, in: folder, terrain)
        .onDisappear { pageAt.wrappedValue = at }
        .onChange(of: cover.isBare) { _, isBare in tools.map?.compassView.isHidden = isBare }
        .sheet(isPresented: $choosing) {
            if shows == .painted {
                SkiPictureSheet()
            } else {
                MapLookSheet(ski: SkiGround.file(in: folder) != nil, solid: shows == .solid, skiDay: route?.legs.isEmpty == false)
            }
        }
    }

    private var playheadIsAway: Bool { timeline != nil && tools.playheadIsAway }
    private var here: RouteDrawing.Point? { at.flatMap { timeline?.place(at: $0) } }
    private var pass: RoutePass? { at.flatMap { timeline?.pass(at: $0) } }
    private var rival: RouteDrawing.Place? { at.flatMap { timeline?.rivalPlace(at: $0) } }
    /// One run brought out of the day has the map's whole attention.
    private var tints: [RouteTint] { picked == nil ? route?.tints ?? [] : [] }
    private var tint: RouteTint? { tints.first { $0.kind == tools.tint } }

    // MARK: on the map

    /// Upright, full screen hangs under 2D and 3D; sideways, under the bar's own in the other corner.
    private func marks(_ isSideways: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                if isSideways {
                    VStack(alignment: .leading, spacing: 0) {
                        dimension
                        scale.padding(.leading, Tokens.s4)
                    }
                    Spacer(minLength: 0)
                    FullScreenButton(cover: $cover).padding(.top, Theme.minTarget + Tokens.s4 * 2).padding(.trailing, Tokens.s4)
                } else {
                    scale.padding([.top, .leading], Tokens.s8)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        dimension
                        FullScreenButton(cover: $cover).padding(.top, route == nil ? Tokens.s4 : 0).padding(.trailing, Tokens.s4)
                    }
                }
            }
            Spacer(minLength: 0)
            if shows == .solid, terrain.isFree, at != nil {
                FollowButton { terrain.isFree = false }.frame(maxWidth: .infinity, alignment: .trailing)
            }
            MapControls(tools: tools, tint: tint, ground: shows, isSideways: isSideways)
            MapCredits(folder: folder).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder private var menu: some View {
        Section {
            // Over any ground: a film needs the heights on the phone, not the 3D view.
            if let card = route?.card, FilmExporter.canFilm(in: folder) {
                let isReady = FilmExporter.shared.film(of: card.activity) != nil
                Button(isReady ? FilmText.ready : FilmText.share, systemImage: isReady ? "play.fill" : "film") { terrain.askForFilm(card) }
            }
            if route?.picture != nil {
                Button(PictureText.share, systemImage: "photo") {
                    terrain.wears = shows == .solid ? (look, tint?.kind) : nil
                    terrain.picturing = true
                }
            }
            if shows == .solid, terrain.scale != nil {
                Button(TerrainText.whole, systemImage: "arrow.counterclockwise") { terrain.returns += 1 }
            }
            if !tints.isEmpty { TintItem(tools: tools, tints: tints, skis: timeline?.skis ?? false) }
            Button("What the map shows", systemImage: "square.3.layers.3d") { choosing = true }
        }
        Section {
            if shows == .flat { PlaceItem(tools: tools) }
            if timeline != nil {
                Button(playheadIsAway ? "Show the playhead" : "Hide the playhead", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { tools.playheadIsAway.toggle() }
            }
        }
    }

    @ViewBuilder private var dimension: some View {
        if let route { MapDimension(ground: $shows, painted: SkiGround.isPainted(route, folder), font: Typeface.map(16, .bold)).fixedSize() }
    }

    @ViewBuilder private var scale: some View {
        if shows == .solid, let words = terrain.scale { TerrainScale(text: words, font: Typeface.map(12)) }
    }

    private func panel(_ timeline: RouteTimeline, _ isSideways: Bool) -> some View {
        PlayheadBar(timeline: timeline, at: $at, picked: picked, isOnMap: true, isSlim: isSideways, terrain: terrain)
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s2)
            .background(Theme.paper)
            // From edge to edge, past the notch too.
            .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1).padding(.horizontal, -100) }
    }

    @ViewBuilder private var ground: some View {
        if shows == .painted, let route {
            SkiPictureGround(route: route, folder: folder, signs: SkiSigns(region: region.skiSigns), picked: picked, here: here, tint: tint, tapped: { cover.tap() })
        } else if shows == .solid, let route {
            RunTerrain(route: route, folder: folder, tint: tint?.kind, here: here, rival: rival, asks: terrain, tapped: { cover.tap() })
        } else {
            TopoMap(route: route, here: here, rival: rival, pass: pass, folder: folder, signs: SkiSigns(region: region.skiSigns), moves: true, tint: tint?.kind, picked: picked, tools: tools, tapped: { cover.tap() })
                .accessibilityIdentifier("full-map")
        }
    }
}

/// Gives a 3D view that a finger moved back to the playhead.
private struct FollowButton: View {
    let act: () -> Void

    var body: some View {
        Button(action: act) {
            Label("Follow", systemImage: "scope")
                .font(Typeface.map(16, .bold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, Tokens.s8)
                .frame(minHeight: Theme.minTarget)
                .background(Theme.raised, in: Capsule())
                .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("The map goes along with the marker again")
        .accessibilityIdentifier("terrain-follow")
        .padding(Tokens.s4)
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

struct TopoMap: UIViewRepresentable {
    let route: RouteDrawing?
    let here: RouteDrawing.Point?
    var rival: RouteDrawing.Place?
    /// Which time over the same ground that is.
    var pass: RoutePass?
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
    /// One tap on the open map; two come closer.
    var tapped: (() -> Void)?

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
        view.tapped = tapped
        view.wear(file: file, dark: dark, route: route, folder: folder, signs: signs) { style }
        view.show(off: MapPart.read(off))
        view.paint(tint: tint)
        view.bring(out: picked)
        if let route { view.mark(here.map(route.place), rival: rival) }
        view.follow(pass)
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
                tint.lines.flatMap { line in line.pieces(route).map { ($0, tint.bands[line.band].id) } }.map { piece, band in
                    feature("LineString", piece.line.map(pair), piece.properties.merging(["tint": tint.kind.rawValue, "band": band]) { $1 })
                }
            }
            sources["route"] = collection(route.pieces.map { feature("LineString", $0.line.map(pair), $0.properties) } + bands + SkiGround.legs(route))
            sources["km"] = collection(route.markers.map { feature("Point", pair($0.at), ["km": $0.number]) })
        }
        json["sources"] = sources
        if let layers = json["layers"] as? [[String: Any]] {
            json["layers"] = TintLayer.added(route?.tints ?? [], to: layers, dark: dark)
        }
        if let file = SkiGround.file(in: folder) { json = SkiStyle.withRegion(json, address: file.absoluteString, signs: signs) }
        if let route, !route.legs.isEmpty { json = SkiStyle.withDay(json) }
        if let route, route.strands != nil, let layers = json["layers"] as? [[String: Any]] {
            json["layers"] = RouteStrands.worn(layers, latitude: route.corners.southWest.lat)
        }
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
        return ((try? JSONSerialization.jsonObject(with: Data(placed.utf8))) as? [String: Any]).map { MapUnits.worn($0) }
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
    var tapped: (() -> Void)?
    private let place = MapSeat()
    /// Where the map stood when it was last framed.
    private var whole: (center: CLLocationCoordinate2D, zoom: Double)?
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
    private var pass: RoutePass?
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
        // The map may reach under the notch; what must stay clear of it is said where it is framed.
        map.automaticallyAdjustsContentInset = false
        addSubview(map)
        if moves { map.addTap(self, #selector(touched)) }
    }

    @objc private func touched() { tapped?() }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let wasWhole = whole.map { abs($0.zoom - map.zoomLevel) < 0.001 && map.isAt($0.center) } ?? false
        let change = place.fit(map, in: self)
        if !framed || change == .turned && wasWhole {
            frameMap()
        } else if change == .resized, wasWhole {
            whole = (map.centerCoordinate, map.zoomLevel)
        }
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
        // Sideways, clear of the notch and of the buttons at the side.
        let screen = window?.bounds.size ?? .zero, isSideways = screen.width > screen.height, notch = window?.safeAreaInsets ?? .zero
        map.setVisibleCoordinateBounds(box, edgePadding: UIEdgeInsets(top: 32, left: 32 + notch.left, bottom: 40, right: 32 + notch.right + (isSideways && tools != nil ? 48 : 0)),
                                       animated: false, completionHandler: nil)
        whole = (map.centerCoordinate, map.zoomLevel)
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
        let at = map.convert(CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon), toPointTo: map), notch = window?.safeAreaInsets ?? .zero
        let room = bounds.insetBy(dx: 60 + max(notch.left, notch.right), dy: 70)
        guard !room.contains(at) else { return }
        let by = CGPoint(x: at.x - min(room.maxX, max(room.minX, at.x)), y: at.y - min(room.maxY, max(room.minY, at.y)))
        map.setCenter(map.convert(CGPoint(x: bounds.midX + by.x, y: bounds.midY + by.y), toCoordinateFrom: map), animated: false)
    }

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        MapSymbols.add(to: style, dark: dark)
        SkiGround.addMarks(signs, to: style)
        SkiGround.bring(out: picked, of: route, in: style)
        fade(style)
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
        guard let style = map.style else { return }
        SkiGround.bring(out: now, of: route, in: style)
        fade(style)
    }

    func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
        guard !reason.isDisjoint(with: [.gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom, .gestureTilt]) else { return }
        NotificationCenter.default.post(name: .mapMoved, object: nil)
    }

    /// The other times over the ground the playhead is on stand back.
    func follow(_ now: RoutePass?) {
        guard now != pass else { return }
        pass = now
        if let style = map.style { fade(style) }
    }

    private func fade(_ style: MLNStyle) { SkiGround.fade(picked: picked != nil, pass: pass, of: route, in: style) }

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

// MARK: - An open map view, turned or made larger

extension MLNMapView {
    /// One tap, once it is sure to be no double tap and no zoom with one finger.
    func addTap(_ target: Any, _ action: Selector) {
        let tap = UITapGestureRecognizer(target: target, action: action)
        for other in gestureRecognizers ?? [] {
            let taps = (other as? UITapGestureRecognizer)?.numberOfTapsRequired ?? 0, before = (other as? UILongPressGestureRecognizer)?.numberOfTapsRequired ?? 0
            if taps > 1 || before > 0 { tap.require(toFail: other) }
        }
        addGestureRecognizer(tap)
    }

    /// Within a point of the screen.
    fileprivate func isAt(_ place: CLLocationCoordinate2D) -> Bool {
        let there = convert(place, toPointTo: self), here = convert(centerCoordinate, toPointTo: self)
        return hypot(there.x - here.x, there.y - here.y) < 1
    }
}

/// Gives a map view its size. Made larger or smaller, nothing on it moves on
/// the screen; turned, its middle and its scale stay.
@MainActor final class MapSeat {
    enum Change { case none, resized, turned }

    private var laid: (size: CGSize, middle: CGPoint)?

    func fit(_ map: MLNMapView, in box: UIView) -> Change {
        let size = box.bounds.size, middle = box.convert(CGPoint(x: box.bounds.midX, y: box.bounds.midY), to: nil), old = laid
        laid = box.window == nil || size.width <= 80 || size.height <= 80 ? nil : (size, middle)
        guard let old, laid != nil, old.size != size else {
            map.frame = box.bounds
            return .none
        }
        let center = map.centerCoordinate
        map.frame = box.bounds
        // The map learns its size in its own layout.
        map.layoutIfNeeded()
        if MapPlaces.isTurn(from: old.size, to: size) { return .turned }
        // Following the phone, it keeps the phone in its middle.
        guard map.userTrackingMode == .none else { return .resized }
        let at = map.convert(center, toPointTo: map)
        map.setCenter(map.convert(CGPoint(x: at.x + middle.x - old.middle.x, y: at.y + middle.y - old.middle.y), toCoordinateFrom: map), animated: false)
        return .resized
    }
}
