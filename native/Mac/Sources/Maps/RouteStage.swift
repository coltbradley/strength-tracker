// A route on the Mac: the painted trail map on a ski day, the 3D view for a
// run. Still on the activity's page; a click gives it the whole pane, with the
// playhead under it. The files that make both are the iPhone's
// (Mac/project.yml), and so is where the ground comes from: `MapAreas`.

import StrengthPresentation
import StrengthReads
import StrengthStyle
import StrengthUI
import SwiftUI

/// A map that has the whole pane.
struct OpenMap: Identifiable {
    let id = UUID()
    let asked: RouteMapRequest
    let folder: URL
    let region: MapRegion
}

struct OpenMapAction {
    var action: @MainActor (OpenMap) -> Void = { _ in }
    @MainActor func callAsFunction(_ map: OpenMap) { action(map) }
}

private struct OpenMapKey: EnvironmentKey {
    static var defaultValue: OpenMapAction { OpenMapAction() }
}

extension EnvironmentValues {
    var openMap: OpenMapAction {
        get { self[OpenMapKey.self] }
        set { self[OpenMapKey.self] = newValue }
    }
}

enum MacMaps {
    /// Sign-out: these maps and pictures say where the last person was.
    @MainActor static func forget() throws {
        // Both are tried, whichever fails.
        let areas = Result { try MapAreas.shared.forget() }, pictures = Result { try SkiPictures.shared.forget() }
        try areas.get()
        try pictures.get()
    }
}

extension View {
    /// The Mac's maps for the endurance pages.
    func routeMaps() -> some View {
        environment(\.routeMap) { AnyView(PageMap(asked: $0)) }
            .environment(\.skiMap) { SkiGround.pack(for: $0) }
    }
}

/// On the activity's page.
struct PageMap: View {
    let asked: RouteMapRequest
    @State private var packs = MapPacks.shared
    @State private var isPlaying = false
    @Environment(\.openMap) private var openMap

    private var here: RouteDrawing.Point? { asked.at.wrappedValue.flatMap { asked.timeline?.place(at: $0) } }

    var body: some View {
        let route = asked.route, region = packs.region(for: route)
        VStack(alignment: .leading, spacing: Tokens.s8) {
            if let region, let folder = packs.folder(region) {
                face(OpenMap(asked: asked, folder: folder, region: region))
            } else {
                RouteView(route: route, here: here, picked: asked.picked).frame(maxWidth: .infinity).frame(height: 260)
                AreaOffer(route: route)
            }
            if let timeline = asked.timeline {
                RouteDeck(timeline: timeline, at: asked.at, isPlaying: $isPlaying, picked: asked.picked, isLarge: false)
            }
        }
        .task(id: "\(MapArea(around: route)?.id ?? "") \(route.legs.isEmpty)") { MapAreas.shared.want(route) }
    }

    private func face(_ map: OpenMap) -> some View {
        let isPainted = SkiGround.isPainted(asked.route, map.folder)
        return Button { openMap(map) } label: {
            Group {
                if isPainted {
                    PagePicture(map: map, here: here)
                } else {
                    PageTerrain(map: map, here: here)
                }
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .padding(Tokens.s4)
                    .background(Theme.raised, in: Circle())
                    .foregroundStyle(Theme.text)
                    .padding(Tokens.s4)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open the map")
        .accessibilityLabel(isPainted ? "Trail map of the resort with the day's runs" : "3D view of the route")
        .accessibilityHint("Opens the map")
        .accessibilityIdentifier("run-map")
        // Beside the button, not in it: the credits open too.
        .overlay(alignment: .bottomTrailing) { MapCredits(folder: map.folder) }
    }
}

/// The painting, still.
private struct PagePicture: View {
    let map: OpenMap
    let here: RouteDrawing.Point?
    @State private var pictures = SkiPictures.shared
    @State private var last: SkiPicture?
    @AppStorage(SkiChoice.look) private var look = PaintedLook.golden
    @AppStorage(SkiChoice.off) private var off = SkiChoice.usuallyOff

    var body: some View {
        let route = map.asked.route, signs = SkiSigns(region: map.region.skiSigns), without = PaintedPart.read(off)
        let key = SkiPictures.key(route, map.folder, signs, look, without)
        Group {
            switch pictures.shown(key, else: last) {
            case .ready(let picture):
                SkiPicturePreview(picture: picture, picked: map.asked.picked, here: here)
                    .onChange(of: picture.key, initial: true) { last = picture }
            case .painting:
                ProgressView { Text("Painting the resort").font(Words.plain) }.frame(maxWidth: .infinity).frame(height: 320).background(Theme.raised)
            case .absent:
                RouteView(route: route, here: here, picked: map.asked.picked).frame(maxWidth: .infinity).frame(height: 260)
            }
        }
        .task(id: key) { pictures.want(route, folder: map.folder, signs: signs, look: look, off: without) }
    }
}

/// The 3D view, still. It is built once the page has been looked at for a
/// moment, so stepping through a list of runs stays quick.
private struct PageTerrain: View {
    let map: OpenMap
    let here: RouteDrawing.Point?
    @State private var isWanted = false

    var body: some View {
        Group {
            if isWanted {
                RunTerrain(route: map.asked.route, folder: map.folder, tint: nil, here: here, moves: false).allowsHitTesting(false)
            } else {
                RouteView(route: map.asked.route, here: here, picked: nil)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 400)
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { isWanted = true }
        }
    }
}

/// The whole pane: the map, how it looks, and the playhead.
struct RouteStage: View {
    let map: OpenMap
    let close: () -> Void

    @State private var at: Double?
    @State private var isPlaying = false
    @State private var ground: MapGround
    @State private var choosing = false
    @FocusState private var hasKeys: Bool
    @AppStorage(MapChoice.tint) private var runTint = ""
    @AppStorage(MapChoice.skiTint) private var skiTint = ""

    init(map: OpenMap, close: @escaping () -> Void) {
        self.map = map
        self.close = close
        _at = State(initialValue: map.asked.at.wrappedValue)
        _ground = State(initialValue: SkiGround.isPainted(map.asked.route, map.folder) ? .painted : .solid)
    }

    private var route: RouteDrawing { map.asked.route }
    private var timeline: RouteTimeline? { map.asked.timeline }
    private var skis: Bool { !route.legs.isEmpty }
    private var here: RouteDrawing.Point? { at.flatMap { timeline?.place(at: $0) } }
    private var rival: RouteDrawing.Place? { at.flatMap { timeline?.rivalPlace(at: $0) } }
    /// One run brought out of the day has the map's whole attention.
    private var tints: [RouteTint] { map.asked.picked == nil ? route.tints : [] }
    private var tint: RouteTint? { tints.first { $0.kind.rawValue == (skis ? skiTint : runTint) } }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Rectangle().fill(Theme.rule).frame(height: 1)
            scene
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    if let tint { TintLegend(tint: tint, ground: ground).frame(maxWidth: 520).padding(Tokens.s8) }
                }
                .overlay(alignment: .bottomTrailing) { MapCredits(folder: map.folder) }
            // Beside the map, never on it.
            if let timeline {
                Rectangle().fill(Theme.rule).frame(height: 1)
                RouteDeck(timeline: timeline, at: $at, isPlaying: $isPlaying, picked: map.asked.picked)
                    .padding(Theme.gutter)
            }
        }
        .background(Theme.paper)
        .focusable()
        .focusEffectDisabled()
        .focused($hasKeys)
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            guard let timeline else { return .ignored }
            isPlaying = false
            at = timeline.step(from: at, back: press.key == .leftArrow, far: press.modifiers.contains(.shift))
            return .handled
        }
        .onKeyPress(.space) {
            guard timeline != nil else { return .ignored }
            isPlaying.toggle()
            return .handled
        }
        .onAppear { hasKeys = true }
        .onChange(of: choosing) { _, isOpen in if !isOpen { hasKeys = true } }
        // The page behind need not follow every step.
        .onDisappear { map.asked.at.wrappedValue = at }
    }

    @ViewBuilder private var scene: some View {
        if ground == .painted {
            SkiPictureGround(route: route, folder: map.folder, signs: SkiSigns(region: map.region.skiSigns), picked: map.asked.picked, here: here, tint: tint)
        } else {
            RunTerrain(route: route, folder: map.folder, tint: tint?.kind, here: here, rival: rival)
        }
    }

    private var bar: some View {
        HStack(spacing: Tokens.s8) {
            Button("Done", action: close).buttonStyle(LinkButtonStyle()).keyboardShortcut(.cancelAction).help("Back to the page (Esc)")
            Text(map.region.name).font(Words.plainStrong).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 0)
            if !tints.isEmpty { colour }
            if SkiGround.isPainted(route, map.folder) { MapDimension(ground: $ground, painted: true, flat: false) }
            Button { choosing = true } label: {
                Image(systemName: "square.3.layers.3d").frame(width: Theme.minTarget, height: Theme.minTarget).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.text)
            .help("What the map shows")
            .accessibilityLabel("What the map shows")
            .accessibilityIdentifier("map-look")
            .popover(isPresented: $choosing, arrowEdge: .bottom) { choices }
        }
        .padding(.horizontal, Theme.gutter)
        .frame(minHeight: 44)
    }

    private var colour: some View {
        Picker("Colour the route by", selection: skis ? $skiTint : $runTint) {
            Text("One colour").tag("")
            ForEach(tints) { Text($0.kind.label(skis: skis)).tag($0.kind.rawValue) }
        }
        .pickerStyle(.menu)
        .font(Words.plain)
        .fixedSize()
        .accessibilityIdentifier("map-tint")
    }

    private var choices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                if ground == .painted {
                    SkiPictureChoices()
                } else {
                    MapLookChoices(ski: SkiGround.file(in: map.folder) != nil, solid: true, skiDay: skis)
                }
                Button("Remove this map from this Mac") {
                    choosing = false
                    MapPacks.shared.remove(map.region)
                    close()
                }
                .buttonStyle(LinkButtonStyle())
                .help("Your runs stay. The map can be fetched again.")
            }
            .padding(Theme.gutter)
        }
        .frame(width: 400, height: 520)
        .background(Theme.paper)
    }
}
