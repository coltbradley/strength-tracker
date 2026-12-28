// "Everywhere you've run" (ST-179): every route on the region's map, softer
// where run once and stronger where repeated, by year and by sport. A tap on a
// line says which runs used it, and one of those opens. What it says and how
// ground is counted is decided in StrengthPresentation (AllRuns.swift).
//
// The routes come from the account's own reads, stay in its folder on this
// phone and are drawn over the map's files here: nothing about them is sent,
// logged or asked of a map provider (ST-177). They are read when this opens, so
// nothing else in the app waits for them.

import CoreLocation
import MapLibre
import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI
import UIKit

struct AllRunsMap: View {
    let reads: any RouteMapReads & EnduranceReads
    let timeZone: TimeZone
    let folder: URL
    let region: MapRegion

    @Environment(\.dismiss) private var dismiss
    @State private var tools: MapTools
    @State private var choosing = false
    @State private var filter = AllRunsFilter()
    @State private var all: AllRuns?
    @State private var shown: AllRunsShown?
    @State private var stale: (reason: StaleReason, at: Date)?
    @State private var asked = false
    @State private var reload = 0
    @State private var list: PickedRuns?
    @State private var cover = MapCover()

    init(reads: any RouteMapReads & EnduranceReads, timeZone: TimeZone, folder: URL, region: MapRegion) {
        self.reads = reads
        self.timeZone = timeZone
        self.folder = folder
        self.region = region
        _tools = State(initialValue: MapTools(region: region))
    }

    var body: some View {
        // The list and the runs opened from it are pages, and pages are upright.
        OpenMap(title: "Everywhere you’ve run", cover: $cover, turns: list == nil, close: { dismiss() }) {
            AllRunsGround(shown: shown, mark: list?.at, folder: folder, signs: SkiSigns(region: region.skiSigns), tools: tools) { place, metres in tapped(place, metres) }
                .accessibilityIdentifier("all-runs-map")
        } marks: { isSideways in
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    filters
                    Spacer(minLength: 0)
                    FullScreenButton(cover: $cover)
                        .padding(.top, isSideways ? Theme.minTarget + Tokens.s4 * 2 : Tokens.s4)
                        .padding(.trailing, Tokens.s4)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    MapControls(tools: tools, offersPlace: true)
                    card.frame(maxWidth: isSideways ? 420 : .infinity).padding(.horizontal, Theme.gutter).padding(.bottom, Tokens.s4)
                    MapCredits(folder: folder)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } foot: { _ in
            EmptyView()
        } more: {
            Button("What the map shows", systemImage: "square.3.layers.3d") { choosing = true }
        }
        .keepsMap(folder)
        .onChange(of: cover.isBare) { _, isBare in tools.map?.compassView.isHidden = isBare }
        .sheet(isPresented: $choosing) { MapLookSheet(ski: SkiGround.file(in: folder) != nil) }
        .sheet(item: $list) { PickedRunsSheet(picked: $0, reads: reads, timeZone: timeZone).staysUpright() }
        .task(id: reload) { await load() }
        .onChange(of: filter) { Task { await show() } }
    }

    // MARK: over the map

    @ViewBuilder private var filters: some View {
        if let all, !all.kinds.isEmpty {
            HStack(spacing: Tokens.s4) {
                if all.kinds.count > 1 || !all.kinds.contains(filter.kind) {
                    chip(filter.kind.label, "all-runs-sport") {
                        Picker("Sport", selection: Binding(get: { filter.kind }, set: { filter = AllRunsFilter(kind: $0) })) {
                            ForEach(all.kinds) { Text($0.label).tag($0) }
                        }
                    }
                }
                if !all.years(filter.kind).isEmpty {
                    chip(filter.year.map { String($0) } ?? "All years", "all-runs-year") {
                        Picker("Year", selection: $filter.year) {
                            Text("All years").tag(Int?.none)
                            ForEach(all.years(filter.kind), id: \.self) { Text(verbatim: String($0)).tag(Int?.some($0)) }
                        }
                    }
                }
            }
            .padding(.leading, Theme.gutter)
            .padding(.top, Tokens.s4)
        }
    }

    private func chip<Choices: View>(_ label: String, _ id: String, @ViewBuilder _ choices: () -> Choices) -> some View {
        Menu(content: choices) {
            Label(label, systemImage: "chevron.down")
                .labelStyle(TrailingIcon())
                .font(Typeface.map(16, .bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, Tokens.s8)
                .frame(minHeight: Theme.minTarget)
                .foregroundStyle(Theme.text)
                .background(Theme.raised, in: Capsule())
                .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
        }
        .accessibilityIdentifier(id)
    }

    /// How many, how far, and what the line's strength means. Opens the list,
    /// which is also the way to a run without tapping a line.
    @ViewBuilder private var card: some View {
        if let shown {
            Button { list = PickedRuns(title: shown.facts, runs: shown.runs, at: nil) } label: {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    HStack {
                        Text(shown.facts).font(Typeface.map(17, .bold)).foregroundStyle(Theme.text)
                        Spacer()
                        if !shown.runs.isEmpty { Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true) }
                    }
                    if !shown.bands.isEmpty { UseLegend(bands: shown.bands) }
                    ForEach(shown.notes, id: \.self) { Text($0).font(Typeface.map(13)).foregroundStyle(Theme.textDim) }
                    if let stale { StaleNote(stale: stale.reason, asOf: stale.at) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle(padding: Tokens.s6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(shown.runs.isEmpty)
            .accessibilityHint("Lists the runs")
            .accessibilityIdentifier("all-runs-facts")
        } else if asked {
            VStack(alignment: .leading, spacing: 0) {
                Text("Your runs could not be read. They need a connection the first time.").font(Typeface.map(15)).foregroundStyle(Theme.text)
                Button("Try again") { reload += 1 }.buttonStyle(LinkButtonStyle())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle(padding: Tokens.s6)
        } else {
            HStack(spacing: Tokens.s4) {
                ProgressView()
                Text("Reading your runs").font(Typeface.map(15)).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
            }
            .cardStyle(padding: Tokens.s6)
        }
    }

    // MARK: what it does

    private func load() async {
        asked = false
        let answer = await reads.recordedRoutes()
        guard !Task.isCancelled else { return }
        if let answer {
            let bounds = MapBounds(south: region.bbox[1], west: region.bbox[0], north: region.bbox[3], east: region.bbox[2])
            let routes = answer.value, zone = timeZone
            let built = await Task.detached(priority: .userInitiated) { AllRuns.build(routes, in: bounds, timeZone: zone) }.value
            guard !Task.isCancelled else { return }
            all = built
            stale = answer.stale.map { (reason: $0, at: answer.fetchedAt) }
            if !built.kinds.contains(filter.kind), let first = built.kinds.first { filter = AllRunsFilter(kind: first) }
            await show()
        }
        asked = true
    }

    /// Off the main thread, so the map keeps moving; an older filter's answer is dropped.
    private func show() async {
        guard let all else { return }
        let want = filter
        let new = await Task.detached(priority: .userInitiated) { all.shown(want) }.value
        if want == filter { shown = new }
    }

    private func tapped(_ place: RouteDrawing.Place, _ metres: Double) {
        // A line opens its runs; the ground beside it is a tap on the map.
        let found = all?.runs(near: place, within: metres, filter)
        cover.tap(metSomething: found != nil)
        guard let found else { return }
        let n = found.runs.count
        list = PickedRuns(title: n == 1 ? "1 run here" : "\(n) runs here", runs: found.runs, at: found.at)
    }
}

private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Tokens.s2) {
            configuration.title
            configuration.icon.font(.system(size: 12, weight: .bold))
        }
    }
}

/// How often ground was run, by the strength of its line.
private struct UseLegend: View {
    let bands: [UseBand]
    @Environment(\.colorScheme) private var scheme
    @AppStorage(MapChoice.look) private var look = MapLook.standard

    var body: some View {
        let color = Color(mapHex: look.swatch(phone: scheme == .dark).route)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Tokens.s6) { entries(color) }
            VStack(alignment: .leading, spacing: Tokens.s1) { entries(color) }
        }
        .font(Typeface.map(13))
        .foregroundStyle(Theme.textDim)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Runs over the same ground: " + bands.map(\.label).joined(separator: ", "))
    }

    private func entries(_ color: Color) -> some View {
        ForEach(bands) { band in
            HStack(spacing: Tokens.s2) {
                Capsule().fill(color.opacity(band.opacity(bold: look.isBold))).frame(width: 18, height: band.width(bold: look.isBold))
                    // The poster's route is white.
                    .overlay(Capsule().stroke(Theme.rule, lineWidth: 0.5))
                Text(band.label).fixedSize()
            }
        }
    }
}

// MARK: - The runs behind a line

struct PickedRuns: Identifiable {
    let id = UUID()
    let title: String
    let runs: [MappedRun]
    /// The ground that was tapped; none for the whole list.
    let at: RouteDrawing.Place?
}

private struct PickedRunsSheet: View {
    let picked: PickedRuns
    let reads: any EnduranceReads
    let timeZone: TimeZone
    @Environment(\.dismiss) private var dismiss
    @State private var open: String?

    var body: some View {
        NavigationStack {
            List(picked.runs) { run in
                Button { open = run.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: Tokens.s1) {
                            Text(verbatim: GivenNames.current.title(ofActivity: run.id, run.title)).font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                            Text(run.facts).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                    }
                    .frame(minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Theme.card)
                .accessibilityIdentifier("all-runs-run-\(run.id)")
            }
            .accessibilityIdentifier("all-runs-list")
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle(picked.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
            .navigationDestination(item: $open) { ActivityScreen(reads: reads, id: $0, timeZone: timeZone, reload: 0) }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - The map

private struct AllRunsGround: UIViewRepresentable {
    let shown: AllRunsShown?
    /// The ground that was tapped.
    let mark: RouteDrawing.Place?
    let folder: URL
    let signs: SkiSigns
    let tools: MapTools
    /// A place, and how many metres a fingertip covers there.
    let tapped: (RouteDrawing.Place, Double) -> Void

    @Environment(\.colorScheme) private var scheme
    @AppStorage(MapChoice.look) private var look = MapLook.standard
    @AppStorage(MapChoice.off) private var off = ""

    func makeUIView(context: Context) -> AllRunsBox { AllRunsBox(tools: tools) }

    static func dismantleUIView(_ view: AllRunsBox, coordinator: ()) { view.close() }

    func updateUIView(_ view: AllRunsBox, context: Context) {
        view.tapped = tapped
        view.wear(file: look.file(phone: scheme == .dark), dark: look.isDark(phone: scheme == .dark), bold: look.isBold, folder: folder, signs: signs)
        view.show(off: MapPart.read(off))
        view.draw(shown, mark: mark)
    }
}

/// The map view: opens where it was last left, else on the runs once they are
/// here. The style holds an empty place for the lines; they are put in it here,
/// so another year never loads the map again.
private final class AllRunsBox: UIView, MLNMapViewDelegate {
    var tapped: ((RouteDrawing.Place, Double) -> Void)?
    private let map = MLNMapView(frame: .zero, styleJSON: TopoMap.blank)
    private let place = MapSeat()
    private let tools: MapTools
    private var file = "", dark = false, folder: URL?, signs = SkiSigns.words
    private var layers: [[String: Any]] = []
    private var off: Set<MapPart> = []
    private var shown: AllRunsShown?
    private var mark: RouteDrawing.Place?
    /// On the region until the runs are here, then on them, once.
    private var framed = false, settled = false

    init(tools: MapTools) {
        self.tools = tools
        super.init(frame: .zero)
        tools.map = map
        map.delegate = self
        map.logoView.isHidden = true
        // MapCredits says it, in sight at all times.
        map.attributionButton.isHidden = true
        map.maximumZoomLevel = 18.5
        map.tintColor = .systemBlue
        addSubview(map)
        map.automaticallyAdjustsContentInset = false
        map.addTap(self, #selector(touched(_:)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    override func layoutSubviews() {
        super.layoutSubviews()
        _ = place.fit(map, in: self)
        frameMap()
    }

    /// The screen is gone. Where the map was left is kept only once it was
    /// somewhere worth keeping.
    func close() { tools.close(map, hasRun: false, wasFramed: settled) }

    @objc private func touched(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: map), at = map.convert(point, toCoordinateFrom: map)
        tapped?(RouteDrawing.Place(latitude: at.latitude, longitude: at.longitude), 22 * map.metersPerPoint(atLatitude: at.latitude))
    }

    private func frameMap() {
        guard bounds.width > 80, bounds.height > 80, !settled else { return }
        // The map learns its size in its own layout.
        map.layoutIfNeeded()
        if !framed, let left = tools.leftAt() {
            map.setCenter(left.center, zoomLevel: left.zoom, animated: false)
            framed = true
            settled = true
            return
        }
        let b = tools.region.bbox
        let box = shown?.bounds ?? MapBounds(south: b[1], west: b[0], north: b[3], east: b[2])
        guard !framed || shown?.bounds != nil else { return }
        map.setVisibleCoordinateBounds(
            MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: box.south, longitude: box.west),
                                ne: CLLocationCoordinate2D(latitude: box.north, longitude: box.east)),
            // Clear of the filters above and the card below.
            edgePadding: bounds.width > bounds.height ? UIEdgeInsets(top: 56, left: 80, bottom: 56, right: 80) : UIEdgeInsets(top: 72, left: 32, bottom: 200, right: 32), animated: false, completionHandler: nil)
        framed = true
        settled = shown?.bounds != nil
        // Debug builds only, as on a run's own map.
        assert(map.zoomLevel > 3, "the map did not open on its place")
    }

    // MARK: how it looks

    func wear(file look: String, dark now: Bool, bold: Bool, folder pack: URL, signs marks: SkiSigns) {
        guard look != file || pack != folder else { return }
        file = look
        dark = now
        folder = pack
        signs = marks
        var shipped = TopoMap.shipped(file: look, folder: pack)
        if let style = shipped, let ski = SkiGround.file(in: pack) { shipped = SkiStyle.withRegion(style, address: ski.absoluteString, signs: marks) }
        layers = shipped?["layers"] as? [[String: Any]] ?? []
        guard let shipped, let data = try? JSONSerialization.data(withJSONObject: AllRuns.style(shipped, bold: bold)) else {
            map.styleJSON = TopoMap.blank
            return
        }
        map.styleJSON = String(decoding: data, as: UTF8.self)
    }

    func show(off now: Set<MapPart>) {
        guard now != off else { return }
        off = now
        if let style = map.style { showParts(style) }
    }

    func draw(_ now: AllRunsShown?, mark place: RouteDrawing.Place?) {
        if now != shown {
            shown = now
            if let style = map.style { putLines(style) }
            frameMap()
        }
        if place != mark {
            mark = place
            if let style = map.style { putMark(style) }
        }
    }

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        MapSymbols.add(to: style, dark: dark)
        SkiGround.addMarks(signs, to: style)
        putLines(style)
        putMark(style)
        showParts(style)
    }

    private func showParts(_ style: MLNStyle) {
        for (id, shown) in MapPart.layers(layers, off: off) { style.layer(withIdentifier: id)?.isVisible = shown }
    }

    private func putLines(_ style: MLNStyle) {
        guard let source = style.source(withIdentifier: AllRuns.source) as? MLNShapeSource else { return }
        source.shape = shown.flatMap { try? MLNShape(data: $0.lines, encoding: String.Encoding.utf8.rawValue) }
    }

    private func putMark(_ style: MLNStyle) {
        guard let source = style.source(withIdentifier: "here") as? MLNShapeSource else { return }
        source.shape = mark.map { p in
            let point = MLNPointFeature()
            point.coordinate = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
            return point
        }
    }

    #if DEBUG
    func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: any Error) {
        if AppModel.isFixture { assertionFailure("the map did not load: \(error)") }
    }
    #endif

    func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
        guard !reason.isDisjoint(with: [.gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom, .gestureTilt]) else { return }
        NotificationCenter.default.post(name: .mapMoved, object: nil)
    }

    // MARK: the phone's position, only ever after a tap on the locate button

    func mapView(_ mapView: MLNMapView, didUpdate userLocation: MLNUserLocation?) { tools.heard(userLocation?.location) }

    func mapView(_ mapView: MLNMapView, didChange mode: MLNUserTrackingMode, animated: Bool) { tools.tracking(mode) }

    func mapView(_ mapView: MLNMapView, didFailToLocateUserWithError error: any Error) {
        if (error as? CLError)?.code == .denied { tools.refused() }
    }

    func mapView(_ mapView: MLNMapView, didChangeLocationManagerAuthorization manager: any MLNLocationManager) {
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted { tools.refused() }
    }
}
