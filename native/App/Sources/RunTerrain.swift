// A run on a 3D model of the ground, to turn, tilt and come close to. The
// heights, the woods, the trails and the names all come from the region's
// files on this phone (ST-177, ST-179). What is drawn is decided in
// StrengthPresentation (Terrain/) and drawn by SceneRenderer. Shared with the
// Mac app; each has its own TerrainStage, where it is moved.

import StrengthPresentation
import StrengthStyle
import SwiftUI

/// What an open map shows: the resort's painted trail map, the flat map or the 3D view.
enum MapGround { case painted, flat, solid }

/// "2D | 3D" on a run's open map, with "Trail map" before them on a ski day.
struct MapDimension: View {
    @Binding var ground: MapGround
    let painted: Bool
    /// The Mac has no flat map.
    var flat = true
    var font = Typeface.sans(16, .bold)

    var body: some View {
        HStack(spacing: 0) {
            if painted { choice("Trail map", "Trail map", on: ground == .painted) { ground = .painted } }
            if flat { choice("2D", "Flat map", on: ground == .flat) { ground = .flat } }
            choice("3D", "3D view", on: ground == .solid) { ground = .solid }
        }
        .background(Theme.raised, in: Capsule())
        .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
        .padding(Tokens.s4)
    }

    private func choice(_ title: String, _ name: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title)
                .font(font)
                .lineLimit(1)
                .foregroundStyle(on ? Theme.onAccent : Theme.text)
                .padding(.horizontal, 10)
                .frame(minWidth: 52, minHeight: Theme.minTarget)
                .background(on ? Theme.accent : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("map-\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
    }
}

#if os(iOS)
/// What the open map's buttons ask of the 3D view, and what it says there.
@MainActor @Observable final class TerrainAsks {
    /// Counts the taps on "Show the whole run".
    var returns = 0
    /// The film's sheet is up: `askForFilm` puts it there, over any of the grounds.
    var filming = false
    /// The picture's page is up.
    var picturing = false
    /// The view itself, for a picture that starts from it.
    let seat = TerrainSeat()
    /// What the open 3D map wears, for a picture of it.
    var wears: (look: MapLook, tint: TintKind?)?
    /// The film of this run that is ready, while it is watched.
    var film: SharedFilm?
    /// The scene of the 3D view that was open, which a film can use again.
    fileprivate(set) var base: SceneBase?

    /// Plays the film of this run or ski day, or asks to make one.
    func askForFilm(_ card: RunCard) {
        if let made = FilmExporter.shared.film(of: card.activity) { film = SharedFilm(url: made) } else { filming = true }
    }
    /// The playhead playing: the view goes along with it.
    var play: RoutePlay?
    /// A finger moved the map while the playhead was on it: it is the person's until "Follow".
    var isFree = false
    /// How tall the heights are drawn; none until there is a model to see.
    fileprivate(set) var scale: String?
    /// What is seen is not yet what was asked for.
    fileprivate(set) var isBuilding = false
}
#endif

/// The 3D view on the page where a still picture is made, which has choices of its own.
struct TerrainPose: Equatable {
    var look: MapLook
    var hidesEnds: Bool
    /// Of its height, how much of the foot is under words.
    var covered: Double
    /// Points on the screen for each point of the picture: its signs are the picture's.
    var scale: Double
}

struct RunTerrain: View {
    let route: RouteDrawing
    let folder: URL
    /// What the route is coloured by.
    let tint: TintKind?
    /// The playhead's place on the route.
    var here: RouteDrawing.Point?
    var rival: RouteDrawing.Place?
    #if os(iOS)
    let asks: TerrainAsks
    /// A tap on the view, also while there is no model in it yet.
    let tapped: () -> Void
    /// Set where it stands for a picture.
    var pose: TerrainPose?
    /// A scene of the same ground that is already there.
    var ready: SceneBase?
    #else
    /// A page's own view stands still, so the page scrolls.
    var moves = true
    #endif

    private enum Stage {
        case building
        case ready(SceneSet)
        case failed
    }

    @Environment(\.colorScheme) private var scheme
    @AppStorage(MapChoice.look) private var chosen = MapLook.standard
    #if os(iOS)
    private var look: MapLook { pose?.look ?? chosen }
    private var hidesEnds: Bool { pose?.hidesEnds ?? false }
    #else
    private var look: MapLook { chosen }
    private let hidesEnds = false
    #endif
    @AppStorage(MapChoice.off) private var runOff = ""
    @AppStorage(MapChoice.skiOff) private var skiOff = MapChoice.usualSkiOff
    private var off: String { route.legs.isEmpty ? runOff : skiOff }
    @State private var stage = Stage.building
    #if os(macOS)
    /// Counts the taps on "Show the whole run".
    @State private var returns = 0
    /// One up for each press on closer, one down for further away.
    @State private var nearer = 0
    #endif

    var body: some View {
        ZStack {
            Theme.paper
            content
        }
        .task(id: "\(look.rawValue) \(scheme == .dark) \(off) \(hidesEnds)") { await build() }
        #if os(iOS)
        .onDisappear {
            asks.scale = nil
            asks.base = nil
        }
        // The whole run asked for is a view of the person's own too.
        .onChange(of: asks.returns) { if here != nil { asks.isFree = true } }
        #endif
    }

    private var base: SceneBase? {
        if case .ready(let set) = stage { return set.base }
        return nil
    }

    @ViewBuilder private var content: some View {
        switch stage {
        case .building:
            waits { ProgressView { Text(TerrainText.building).foregroundStyle(Theme.text) } }
        case .failed:
            waits {
                Text(MapHome.device == "Mac" ? TerrainText.failedAlone : TerrainText.failed)
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                    .padding(32)
                    .accessibilityIdentifier("terrain-failed")
            }
        case .ready(let set):
            stage(set)
                #if os(macOS)
                .overlay(alignment: .topLeading) { if moves { TerrainScale(text: Self.scale(set)).padding(Tokens.s8) } }
                .overlay(alignment: .topTrailing) { if moves { actions } }
                #endif
        }
    }

    /// The iPhone's controls are the open map's own, and a tap here is one on the map.
    private func waits(@ViewBuilder _ words: () -> some View) -> some View {
        #if os(iOS)
        words()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(perform: tapped)
        #else
        words()
        #endif
    }

    private static func scale(_ set: SceneSet) -> String { set.base.hasCity ? TerrainText.townScale : TerrainText.scale }

    private func stage(_ set: SceneSet) -> some View {
        #if os(iOS)
        TerrainView(set: set, tint: tint, gradesAreDark: SceneLook.gradesAreDark(look), returns: asks.returns, here: here.map(route.place), rival: rival,
                    play: asks.play, isFree: asks.isFree, taken: { asks.isFree = true }, tapped: tapped,
                    seat: asks.seat, covered: Float(pose?.covered ?? 0), signs: pose.map { CGFloat($0.scale) })
        #else
        TerrainView(set: set, tint: tint, gradesAreDark: SceneLook.gradesAreDark(look), returns: returns, nearer: nearer, moves: moves, here: here.map(route.place), rival: rival)
        #endif
    }

    #if os(macOS)
    private var actions: some View {
        VStack(alignment: .trailing, spacing: Tokens.s4) {
            round("arrow.counterclockwise", TerrainText.whole, "terrain-whole") { returns += 1 }
            round("plus", "Closer (⌘+)", "terrain-closer") { nearer += 1 }.keyboardShortcut("=")
            round("minus", "Further away (⌘−)", "terrain-further") { nearer -= 1 }.keyboardShortcut("-")
        }
        // Under the 2D and 3D buttons.
        .padding(.top, Theme.minTarget + Tokens.s4 * 2)
        .padding(.trailing, Tokens.s4)
    }

    private func round(_ symbol: String, _ name: String, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.text)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .background(Theme.raised, in: Circle())
                .overlay(Circle().stroke(Theme.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }
    #endif

    private func build() async {
        // A change of look keeps the old one in sight until the new one is ready.
        if case .failed = stage { stage = .building }
        #if os(iOS)
        asks.isBuilding = true
        #endif
        let route = self.route, folder = self.folder, hidesEnds = self.hidesEnds
        #if os(iOS)
        let kept = base ?? ready
        #else
        let kept = base
        #endif
        let look = self.look, dark = scheme == .dark, off = MapPart.read(self.off)
        do {
            let set = try await Task.detached(priority: .userInitiated) { () throws -> SceneSet in
                let shop = try SceneShop.open()
                let scene = try kept?.scene ?? RunScene(route, folder: folder) { tile in try autoreleasepool { try TerrainImage.pixels(tile) } }
                let light = scene.light(look, dark: dark), base: SceneBase
                if let kept, kept.look == light, kept.hasCity == scene.dressed(for: off).hasCity {
                    base = kept
                } else {
                    base = try SceneBase(shop, scene, light, off: off, sharing: kept)
                }
                guard let line = SceneLine(scene.model, hideEnds: hidesEnds) else { throw RunScene.Failure.noGround }
                let dressing = SceneDressing(scene, look: light, line: line, off: off, plants: SceneDressing.livePlants, hidesFollowed: true, advance: SceneType.advance)
                return try SceneSet(shop, base, dressing, items: SceneSigns.items(scene.model.labels), off: off)
            }.value
            try Task.checkCancellation()
            stage = .ready(set)
            #if os(iOS)
            asks.scale = Self.scale(set)
            asks.isBuilding = false
            asks.base = set.base
            #endif
        } catch is CancellationError {
            // The view closed, or the look changed and it is building again.
        } catch {
            guard !Task.isCancelled else { return }
            #if os(iOS)
            asks.scale = nil
            asks.isBuilding = false
            #endif
            #if DEBUG
            if MapHome.isFixture { assertionFailure("the 3D view was not built: \(error)") }
            #endif
            stage = .failed
        }
    }
}

/// Said on the view itself: the hills are drawn taller than they are.
struct TerrainScale: View {
    let text: String
    var font = Typeface.sans(12)

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, Tokens.s4).padding(.vertical, 4)
            .background(Theme.raised.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
            // Beside the 2D and 3D buttons.
            .frame(maxWidth: 190, alignment: .leading)
    }
}
