// Making a still picture of a run or ski day: the map is placed with the
// fingers right in the picture, and the layout, the map's look and the numbers
// are picked under it. Drawn here on the phone, handed to the system's share
// sheet and kept nowhere.

import StrengthPresentation
import SwiftUI

extension View {
    /// The picture's page, for a map or a run's own page: put up by `picturing`.
    func makesPictures(of route: RouteDrawing, in folder: URL?, _ asks: TerrainAsks) -> some View {
        @Bindable var asks = asks
        return fullScreenCover(isPresented: $asks.picturing) {
            if let picture = route.picture {
                RoutePictureSheet(route: route, picture: picture, folder: folder.flatMap { FilmExporter.canFilm(in: $0) ? $0 : nil },
                                  base: asks.base, start: asks.seat.view, wears: asks.wears)
            }
        }
    }
}

/// A picture of this run or ski day, on its own page. The line alone needs no map.
struct PictureHere: View {
    let route: RouteDrawing
    let folder: URL?
    @State private var asks = TerrainAsks()

    var body: some View {
        if route.picture != nil {
            Button { asks.picturing = true } label: { Label(PictureText.ask, systemImage: "photo") }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("picture-here")
                .makesPictures(of: route, in: folder, asks)
        }
    }
}

struct RoutePictureSheet: View {
    let route: RouteDrawing
    let picture: RoutePicture
    /// Where the heights are, when this phone has them.
    let folder: URL?
    /// The open 3D view's scene, which this one can use too, and where it looks from.
    let base: SceneBase?
    let start: TerrainSeat.View?
    /// What it wears, which this picture then wears too.
    var wears: (look: MapLook, tint: TintKind?)?

    private enum Part: String, CaseIterable { case layout = "Layout", map = "Map", numbers = "Numbers" }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @AppStorage("route-picture") private var saved = ""
    @AppStorage(MapChoice.look) private var mapLook = MapLook.standard
    /// On each time: leaving the ends in is a choice for one picture.
    @State private var hidesEnds = true
    @State private var part = Part.layout
    @State private var asks = TerrainAsks()
    @State private var placed = LinePlacement()
    @State private var held = (zoom: 1.0, turn: 0.0, x: 0.0, y: 0.0)
    /// Nothing says any more how it is placed once a finger did.
    @State private var hasPlaced = false
    @State private var isDrawing = false
    @State private var hasFailed = false
    @State private var file: ExportFile?

    /// The first picture wears what the person's maps do.
    private var kept: PictureChoice {
        var out = PictureChoice.read(saved)
        if saved.isEmpty, PictureChoice.looks.contains(mapLook) { out.look = mapLook }
        return out
    }

    /// As it was saved, less what this activity or this phone cannot show.
    private var choice: PictureChoice {
        var out = kept
        if folder == nil { out.look = nil }
        if let kind = out.tint, !route.tints.contains(where: { $0.kind == kind }) { out.tint = nil }
        return out
    }

    private func change(_ act: (inout PictureChoice) -> Void) {
        // From what was saved: a choice this activity has no use for is kept for the next.
        var now = kept
        act(&now)
        saved = now.saved
    }

    private var isReady: Bool { choice.look == nil || asks.scale != nil && !asks.isBuilding }
    private var credit: [String] { choice.look == nil ? [] : MapSource.credit(asks.base?.scene.sources ?? MapSource.ground) }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let isWide = geo.size.width > geo.size.height
                // Beside a wide window the button takes nothing from the picture.
                let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    preview
                    VStack(spacing: 0) {
                        controls
                        send
                    }
                    .frame(width: isWide ? geo.size.width * 0.45 : nil, height: isWide ? nil : max(300, geo.size.height * 0.43))
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(PictureText.share)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("route-picture-close") }
                ToolbarItem(placement: .primaryAction) {
                    Button(PictureText.whole, systemImage: "arrow.counterclockwise", action: whole).accessibilityIdentifier("route-picture-whole")
                }
            }
        }
        .onAppear {
            asks.seat.isKept = true
            asks.seat.start = start
            guard let wears, PictureChoice.looks.contains(wears.look) else { return }
            change { ($0.look, $0.tint) = (wears.look, wears.tint) }
        }
        .sheet(item: $file, onDismiss: clear) { file in
            ShareSheet(items: [file.url]) { self.file = nil }
                .presentationDetents([.medium, .large])
        }
    }

    private var send: some View {
        Button(PictureText.share) { Task { await share() } }
            .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
            .disabled(!isReady || isDrawing)
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s4)
            .background(Theme.paper)
            .accessibilityIdentifier("route-picture-share")
    }

    private func whole() {
        withAnimation(.snappy) { placed = LinePlacement() }
        held = (1, 0, 0, 0)
        asks.seat.start = nil
        asks.returns += 1
    }

    // MARK: the picture

    private var preview: some View {
        GeometryReader { geo in
            let choice = self.choice, frame = picture.frame(choice), place = frame.place
            let scale = max(0.1, min((geo.size.width - 24) / PictureFrame.width, (geo.size.height - 16) / frame.height))
            ZStack(alignment: .topLeading) {
                Color(mapHex: choice.ink(skis: picture.isSkiDay).paper)
                ground(choice, frame, scale)
                    .frame(width: place.width * scale, height: place.height * scale)
                    .clipShape(RoundedRectangle(cornerRadius: choice.corner * scale))
                    .offset(x: place.minX * scale, y: place.minY * scale)
                PictureWords(picture: picture, choice: choice, credit: credit)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: PictureFrame.width * scale, height: frame.height * scale, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(width: PictureFrame.width * scale, height: frame.height * scale)
            .clipped()
            .overlay(Rectangle().stroke(Theme.rule, lineWidth: 1).allowsHitTesting(false))
            .overlay(alignment: .top) {
                if !hasPlaced, isReady {
                    Text(choice.look == nil ? PictureText.placeLine : PictureText.placeMap).font(Typeface.sans(12, .bold, relativeTo: .caption))
                        .foregroundStyle(.white).padding(.horizontal, Tokens.s5).padding(.vertical, Tokens.s2)
                        .background(.black.opacity(0.66), in: Capsule())
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .padding(.top, Tokens.s4).allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: asks.isFree) { if asks.isFree { hasPlaced = true } }
        .onChange(of: placed) { if placed != LinePlacement() { hasPlaced = true } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(picture.spoken(choice))
        .accessibilityIdentifier("route-picture")
    }

    @ViewBuilder private func ground(_ choice: PictureChoice, _ frame: PictureFrame, _ scale: CGFloat) -> some View {
        if let look = choice.look, let folder {
            RunTerrain(route: route, folder: folder, tint: choice.tint, asks: asks, tapped: {},
                       pose: TerrainPose(look: look, hidesEnds: hidesEnds, covered: frame.covered, scale: scale), ready: base)
        } else {
            RouteInk(route: route, choice: choice, hidesEnds: hidesEnds, placed: placed, covered: frame.covered, scale: scale)
                .contentShape(Rectangle())
                .gesture(fingers(scale))
                .onTapGesture(count: 2, perform: whole)
                .accessibilityElement()
                .accessibilityLabel("Route line")
                .accessibilityIdentifier("route-ink")
                .accessibilityActions {
                    Button("Larger") { placed.scale(1.3) }
                    Button("Smaller") { placed.scale(1 / 1.3) }
                    Button("Turn left") { placed.turn -= .pi / 8 }
                    Button("Turn right") { placed.turn += .pi / 8 }
                    Button("Move up") { placed.move(0, -30) }
                    Button("Move down") { placed.move(0, 30) }
                    Button("Move left") { placed.move(-30, 0) }
                    Button("Move right") { placed.move(30, 0) }
                    Button(PictureText.whole, action: whole)
                }
        }
    }

    /// One finger moves the line; two make it larger and turn it.
    private func fingers(_ scale: CGFloat) -> some Gesture {
        let drag = DragGesture(minimumDistance: 4)
            .onChanged { g in
                let x = g.translation.width / scale, y = g.translation.height / scale
                placed.move(x - held.x, y - held.y)
                (held.x, held.y) = (x, y)
            }
            .onEnded { _ in (held.x, held.y) = (0, 0) }
        let pinch = MagnifyGesture()
            .onChanged { g in
                placed.scale(g.magnification / held.zoom)
                held.zoom = g.magnification
            }
            .onEnded { _ in held.zoom = 1 }
        let twist = RotateGesture()
            .onChanged { g in
                placed.turn += g.rotation.radians - held.turn
                held.turn = g.rotation.radians
            }
            .onEnded { _ in held.turn = 0 }
        return drag.simultaneously(with: pinch).simultaneously(with: twist)
    }

    // MARK: the choices

    private var controls: some View {
        VStack(spacing: Tokens.s4) {
            Picker("Change", selection: $part) { ForEach(Part.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("route-picture-part")
                .padding(.horizontal, Theme.gutter)
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s6) {
                    if hasFailed { Text(PictureText.failed).foregroundStyle(Theme.danger) }
                    switch part {
                    case .layout: layouts
                    case .map: maps
                    case .numbers: numbers
                    }
                }
                .font(Typeface.sans(16))
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, Tokens.s4)
            }
        }
        .padding(.top, Tokens.s4)
    }

    @ViewBuilder private var layouts: some View {
        choices(PictureChoice.Layout.allCases, \.label, "layout", isOn: { $0 == choice.layout }) { l in change { $0.layout = l } }
        Picker("Shape", selection: Binding(get: { choice.shape }, set: { shape in change { $0.shape = shape } })) {
            ForEach(PictureChoice.Shape.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("route-picture-shape")
        if choice.layout == .plain || choice.look == nil { paper }
    }

    private var paper: some View {
        Picker("Paper", selection: Binding(get: { choice.isDark }, set: { dark in change { $0.isDark = dark } })) {
            Text("Light").tag(false)
            Text("Dark").tag(true)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("route-picture-paper")
    }

    @ViewBuilder private var maps: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.s4) {
                swatch(nil, PictureText.lineOnly)
                if folder != nil { ForEach(PictureChoice.looks) { swatch($0, $0.label) } }
            }
            .padding(2)
        }
        if folder == nil { Text(PictureText.noMap).font(Words.note).foregroundStyle(Theme.textDim) }
        if !route.tints.isEmpty {
            LabeledContent("Colour the route by") {
                Picker("Colour the route by", selection: Binding(get: { choice.tint }, set: { tint in change { $0.tint = tint } })) {
                    Text("One colour").tag(TintKind?.none)
                    ForEach(route.tints) { Text($0.kind.label(skis: picture.isSkiDay)).tag(TintKind?.some($0.kind)) }
                }
                .accessibilityIdentifier("route-picture-tint")
            }
            .frame(minHeight: Theme.minTarget)
        }
        VStack(alignment: .leading, spacing: 0) {
            Toggle(FilmText.hide, isOn: $hidesEnds).frame(minHeight: Theme.minTarget).tint(Theme.accent).accessibilityIdentifier("route-picture-hide-ends")
            Text(PictureText.hideMore).font(Words.note).foregroundStyle(Theme.textDim)
        }
    }

    private func swatch(_ look: MapLook?, _ name: String) -> some View {
        let isOn = choice.look == look
        return Button { change { $0.look = look } } label: {
            VStack(spacing: Tokens.s2) {
                let c = look?.swatch(phone: scheme == .dark, solid: true)
                Canvas { g, size in
                    let hill = Path { p in p.addLines([(0, 1), (0.35, 0.35), (0.55, 0.7), (0.75, 0.45), (1, 1)].map { CGPoint(x: $0.0 * size.width, y: $0.1 * size.height) }) }
                    let way = Path { p in p.addLines([(0.08, 0.85), (0.35, 0.5), (0.62, 0.75), (0.92, 0.25)].map { CGPoint(x: $0.0 * size.width, y: $0.1 * size.height) }) }
                    g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(c.map { Color(mapHex: $0.land) } ?? Theme.card))
                    if let c { g.fill(hill, with: .color(Color(mapHex: c.hill))) }
                    g.stroke(way, with: .color(c.map { Color(mapHex: $0.route) } ?? Theme.text), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 76, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(name).font(Typeface.sans(13, isOn ? .bold : .regular, relativeTo: .footnote)).lineLimit(1).fixedSize()
            }
            .padding(6)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isOn ? Theme.accent : Theme.rule, lineWidth: isOn ? 3 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("route-picture-look-\(look?.rawValue ?? "line")")
    }

    @ViewBuilder private var numbers: some View {
        if choice.layout == .map {
            Text("This layout has no words. Pick another to add numbers.").foregroundStyle(Theme.textDim)
        } else {
            choices(picture.figures, \.label, "figure", isOn: { choice.figures.contains($0.kind) }) { f in
                change { if $0.figures.remove(f.kind) == nil { $0.figures.insert(f.kind) } }
            }
            let chosen = picture.figures.filter { choice.figures.contains($0.kind) }
            if choice.layout == .large, chosen.count > 1 {
                LabeledContent(PictureText.large) {
                    Picker(PictureText.large, selection: Binding(get: { picture.shown(choice).first?.kind ?? choice.large }, set: { kind in change { $0.large = kind } })) {
                        ForEach(chosen) { Text($0.label).tag($0.kind) }
                    }
                    .accessibilityIdentifier("route-picture-large")
                }
                .frame(minHeight: Theme.minTarget)
            }
            let shown = picture.shown(choice).count
            if shown < chosen.count { Text(PictureText.room(shown)).font(Words.note).foregroundStyle(Theme.textDim) }
            let bands = PictureChoice.Band.allCases.filter { $0 == .none || $0 == .heights && !picture.heights.isEmpty || $0 == .splits && !picture.splits.isEmpty }
            if bands.count > 1 {
                Text("Under the numbers").font(Typeface.sans(16, .bold))
                Picker("Under the numbers", selection: Binding(get: { picture.band(choice) }, set: { band in change { $0.band = band } })) {
                    ForEach(bands) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("route-picture-band")
            }
        }
    }

    /// Buttons that flow onto as many rows as they need.
    private func choices<T: Identifiable>(_ all: [T], _ name: KeyPath<T, String>, _ kind: String, isOn: @escaping (T) -> Bool, act: @escaping (T) -> Void) -> some View where T.ID == String {
        ChipFlow {
            ForEach(all) { one in
                let on = isOn(one)
                Button { act(one) } label: {
                    Text(one[keyPath: name]).font(Typeface.sans(15, on ? .bold : .regular)).foregroundStyle(on ? Theme.onAccent : Theme.text)
                        .padding(.horizontal, Tokens.s6).frame(minHeight: Theme.minTarget)
                        .background(on ? Theme.accent : Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(on ? Theme.accent : Theme.rule, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("route-picture-\(kind)-\(one.id)")
            }
        }
    }

    // MARK: sending it

    /// Pixels to a point of the picture: 1,440 wide.
    private static let sharp: CGFloat = 3.6

    private var place: URL { FileManager.default.temporaryDirectory.appendingPathComponent("route-picture", isDirectory: true) }

    private func share() async {
        guard !isDrawing else { return }
        isDrawing = true
        defer { isDrawing = false }
        let choice = self.choice, frame = picture.frame(choice)
        do {
            let drawn: UIImage?
            if choice.look != nil {
                // Never a picture with the ends on it that were to be left off.
                guard let stage = asks.seat.stage, stage.hidesEnds == hidesEnds else { throw SceneFailure.stopped }
                let map = try await stage.still(wide: Int((frame.place.width * Self.sharp).rounded()))
                drawn = image(choice) { Image(decorative: map, scale: 1).resizable() }
            } else {
                drawn = image(choice) { RouteInk(route: route, choice: choice, hidesEnds: hidesEnds, placed: placed, covered: frame.covered) }
            }
            // A photograph's format for a map; a line on paper stays clean as it is.
            guard let drawn, let data = choice.look == nil ? drawn.pngData() : drawn.jpegData(compressionQuality: 0.94) else { throw SceneFailure.noMemory }
            clear()
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let url = place.appendingPathComponent(picture.fileName + (choice.look == nil ? ".png" : ".jpg"))
            try data.write(to: url, options: .completeFileProtectionUnlessOpen)
            hasFailed = false
            file = ExportFile(url: url)
        } catch {
            #if DEBUG
            if MapHome.isFixture { assertionFailure("the picture was not made: \(error)") }
            #endif
            hasFailed = true
        }
    }

    private func image(_ choice: PictureChoice, @ViewBuilder _ ground: @escaping () -> some View) -> UIImage? {
        let renderer = ImageRenderer(content: RoutePictureView(picture: picture, choice: choice, credit: credit, ground: ground))
        renderer.scale = Self.sharp
        renderer.isOpaque = true
        return renderer.uiImage
    }

    /// Sent, saved or thought better of: nothing is left behind.
    private func clear() { try? FileManager.default.removeItem(at: place) }
}

/// Left to right, then on to the next row.
private struct ChipFlow: Layout {
    var gap: CGFloat = 8

    private func places(_ width: CGFloat, _ views: Subviews) -> (at: [CGRect], height: CGFloat) {
        var out: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, high: CGFloat = 0
        for view in views {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width { (x, y, high) = (0, y + high + gap, 0) }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + gap
            high = max(high, size.height)
        }
        return (out, y + high)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 10_000, made = places(width, subviews)
        return CGSize(width: width == 10_000 ? made.at.map(\.maxX).max() ?? 0 : width, height: made.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, at) in zip(subviews, places(bounds.width, subviews).at) {
            view.place(at: CGPoint(x: bounds.minX + at.minX, y: bounds.minY + at.minY), proposal: ProposedViewSize(at.size))
        }
    }
}
