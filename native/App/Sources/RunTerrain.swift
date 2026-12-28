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
                .font(Typeface.sans(16, .bold))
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

struct RunTerrain: View {
    let route: RouteDrawing
    let folder: URL
    /// What the route is coloured by.
    let tint: TintKind?
    /// The playhead's place on the route.
    var here: RouteDrawing.Point?
    var rival: RouteDrawing.Place?
    /// A page's own view stands still, so the page scrolls.
    var moves = true

    private enum Stage {
        case building
        case ready(SceneSet)
        case failed
    }

    @Environment(\.colorScheme) private var scheme
    @AppStorage(MapChoice.look) private var look = MapLook.standard
    @AppStorage(MapChoice.off) private var runOff = ""
    @AppStorage(MapChoice.skiOff) private var skiOff = MapChoice.usualSkiOff
    private var off: String { route.legs.isEmpty ? runOff : skiOff }
    @State private var stage = Stage.building
    /// Counts the taps on "Show the whole run".
    @State private var returns = 0
    #if os(iOS)
    @State private var filming = false
    @State private var film: SharedFilm?
    #else
    /// One up for each press on closer, one down for further away.
    @State private var nearer = 0
    #endif

    var body: some View {
        ZStack {
            Theme.paper
            content
        }
        .task(id: "\(look.rawValue) \(scheme == .dark) \(off)") { await build() }
        #if os(iOS)
        .sheet(isPresented: $filming) {
            FilmSheet(route: route, folder: folder, base: base, look: look, isDark: scheme == .dark)
        }
        .filmViewer($film)
        #endif
    }

    private var base: SceneBase? {
        if case .ready(let set) = stage { return set.base }
        return nil
    }

    @ViewBuilder private var content: some View {
        switch stage {
        case .building:
            ProgressView { Text(TerrainText.building).foregroundStyle(Theme.text) }
        case .failed:
            Text(MapHome.device == "Mac" ? TerrainText.failedAlone : TerrainText.failed)
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .padding(32)
                .accessibilityIdentifier("terrain-failed")
        case .ready(let set):
            stage(set)
                .overlay(alignment: .topLeading) { if moves { scale(set.base.hasCity) } }
                .overlay(alignment: .topTrailing) { if moves { actions } }
        }
    }

    private func stage(_ set: SceneSet) -> some View {
        #if os(iOS)
        TerrainView(set: set, tint: tint, gradesAreDark: SceneLook.gradesAreDark(look), returns: returns, here: here.map(route.place), rival: rival)
        #else
        TerrainView(set: set, tint: tint, gradesAreDark: SceneLook.gradesAreDark(look), returns: returns, nearer: nearer, moves: moves, here: here.map(route.place), rival: rival)
        #endif
    }

    private func scale(_ hasCity: Bool) -> some View {
        Text(hasCity ? TerrainText.townScale : TerrainText.scale)
            .font(Typeface.sans(12))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, Tokens.s4).padding(.vertical, 4)
            .background(Theme.raised.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
            // Beside the 2D and 3D buttons.
            .frame(maxWidth: 190, alignment: .leading)
            .padding(Tokens.s8)
    }

    private var actions: some View {
        VStack(alignment: .trailing, spacing: Tokens.s4) {
            round("arrow.counterclockwise", TerrainText.whole, "terrain-whole") { returns += 1 }
            #if os(iOS)
            if let card = route.card {
                if let made = FilmExporter.shared.film(of: card.activity) {
                    round("play.fill", FilmText.ready, "terrain-film") { film = SharedFilm(url: made) }
                } else {
                    round("film", FilmText.share, "terrain-film") { filming = true }
                }
            }
            #else
            round("plus", "Closer (⌘+)", "terrain-closer") { nearer += 1 }.keyboardShortcut("=")
            round("minus", "Further away (⌘−)", "terrain-further") { nearer -= 1 }.keyboardShortcut("-")
            #endif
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

    private func build() async {
        // A change of look keeps the old one in sight until the new one is ready.
        if case .failed = stage { stage = .building }
        let route = self.route, folder = self.folder, kept = base
        let look = self.look, dark = scheme == .dark, off = MapPart.read(self.off)
        do {
            let set = try await Task.detached(priority: .userInitiated) { () throws -> SceneSet in
                let shop = try SceneShop.open()
                let scene = try kept?.scene ?? RunScene(route, folder: folder) { tile in try autoreleasepool { try TerrainImage.pixels(tile) } }
                let light = SceneLook.of(look, dark: dark, scene.setting(nil)), base: SceneBase
                if let kept, kept.look == light, kept.hasCity == scene.dressed(for: off).hasCity {
                    base = kept
                } else {
                    base = try SceneBase(shop, scene, light, off: off, sharing: kept)
                }
                guard let line = SceneLine(scene.model) else { throw RunScene.Failure.noGround }
                let dressing = SceneDressing(scene, look: light, line: line, off: off, plants: SceneDressing.livePlants, hidesFollowed: true, advance: SceneType.advance)
                return try SceneSet(shop, base, dressing, items: SceneSigns.items(scene.model.labels), off: off)
            }.value
            try Task.checkCancellation()
            stage = .ready(set)
        } catch is CancellationError {
            // The view closed, or the look changed and it is building again.
        } catch {
            guard !Task.isCancelled else { return }
            #if DEBUG
            if MapHome.isFixture { assertionFailure("the 3D view was not built: \(error)") }
            #endif
            stage = .failed
        }
    }
}
