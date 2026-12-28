// The open map's screen: the map, the bar, what lies on the map and what stands
// under it, upright and sideways, and all of it out of sight after a tap. What
// is hidden when, and where everything stands, is decided in
// StrengthPresentation (OpenMap.swift).

import StrengthPresentation
import SwiftUI
import UIKit

struct OpenMap<Ground: View, Marks: View, Foot: View, More: View>: View {
    let title: String
    @Binding var cover: MapCover
    /// False while a page of the app lies over the map.
    var turns = true
    /// The playhead was put away by itself.
    var footIsAway = false
    let close: () -> Void
    @ViewBuilder let ground: () -> Ground
    /// On the map, clear of the notch. It is told whether the phone is sideways.
    @ViewBuilder let marks: (Bool) -> Marks
    @ViewBuilder let foot: (Bool) -> Foot
    /// What this map can do that is not wanted at every look: the menu's first items.
    @ViewBuilder let more: () -> More

    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitches
    /// This map's place with MapRotation.
    @State private var seat = UUID()
    @State private var isClosing = false
    @State private var isReporting = false
    /// While the screen turns the controls are away: they would slide across the map.
    @State private var isTurning = false

    var body: some View {
        GeometryReader { room in
            let safe = room.safeAreaInsets, isSideways = room.size.width > room.size.height
            let edges = MapEdges(top: safe.top, leading: safe.leading, bottom: safe.bottom, trailing: safe.trailing)
            // Each in a stack, which is one view to the layout whatever is in it.
            MapLayout(edges: edges, isSideways: isSideways, isBare: cover.isBare, footIsAway: footIsAway) {
                ZStack { ground() }
                veiled(cover.isBare) { bar(isSideways, safe.top) }
                veiled(cover.isBare) { marks(isSideways) }
                veiled(cover.isBare) { FilmChip() }
                veiled(cover.isBare || footIsAway) { foot(isSideways) }
            }
            .ignoresSafeArea()
            .onChange(of: isSideways) { isTurning = !isStill && !cover.isAssisted }
        }
        .background(Theme.paper.ignoresSafeArea())
        .statusBarHidden(cover.isBare)
        .persistentSystemOverlays(cover.isBare ? .hidden : .automatic)
        .accessibilityAction(.escape) { shut() }
        .sheet(isPresented: $isReporting) { ReportSheet(screen: "Map") }
        .onChange(of: hasVoiceOver || hasSwitches, initial: true) { _, isOn in cover.isAssisted = isOn }
        .task(id: isTurning) {
            guard isTurning else { return }
            try? await Task.sleep(for: .milliseconds(400))
            isTurning = false
        }
        .onChange(of: turns) { _, turns in MapRotation.shared.sit(seat, turns: turns) }
        .onAppear { MapRotation.shared.sit(seat, turns: turns) }
        .onDisappear { MapRotation.shared.leave(seat) }
    }

    /// Out of sight, out of reach and out of VoiceOver's way, but still there:
    /// a playhead that is playing goes on.
    private func veiled(_ isAway: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        ZStack { content() }
            .opacity(isAway || isTurning ? 0 : 1)
            .animation(isStill || isTurning ? nil : .easeOut(duration: 0.2), value: isAway || isTurning)
            .allowsHitTesting(!isAway && !isTurning)
            // Not while it turns: a button hidden then keeps the point to press it had before.
            .accessibilityHidden(isAway)
    }

    private func bar(_ isSideways: Bool, _ above: CGFloat) -> some View {
        HStack(spacing: isSideways ? Tokens.s4 : 0) {
            if !isSideways {
                Text(title)
                    .font(Typeface.map(17, .bold))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(Theme.text)
                    .padding(.leading, Tokens.s4)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Tokens.s4)
            }
            Menu("More", systemImage: "ellipsis") {
                more()
                Section {
                    // Turning the phone does it too, but not with its rotation lock on.
                    Button(isSideways ? "Turn the map upright" : "Turn the map sideways", systemImage: "rotate.right") { MapRotation.shared.press() }
                    Button("Report a problem", systemImage: "ladybug") { isReporting = true }
                }
            }
            .menuOrder(.fixed)
            .menuStyle(.button)
            .buttonStyle(MapIcon(isRaised: isSideways))
            .accessibilityIdentifier("map-more")
            Button(action: shut) {
                Text("Done")
                    .font(Typeface.map(17, .bold))
                    .foregroundStyle(Theme.text)
                    .fixedSize()
                    .padding(.horizontal, Tokens.s6)
                    .frame(minHeight: Theme.minTarget)
                    .background { if isSideways { Capsule().fill(Theme.raised).stroke(Theme.rule, lineWidth: 1) } }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(isSideways ? Tokens.s4 : 2)
        .background { if !isSideways { Theme.paper.padding(.top, -above) } }
    }

    private func shut() {
        guard !isClosing else { return }
        isClosing = true
        let wasSideways = MapRotation.shared.isSideways
        MapRotation.shared.leave(seat)
        guard wasSideways else { return finish() }
        // The page behind is first seen when the screen is upright again.
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            finish()
        }
    }

    private func finish() {
        close()
        isClosing = false
    }
}

/// The map, the bar, the marks, the film's chip and the foot, in that order.
private struct MapLayout: Layout {
    let edges: MapEdges
    let isSideways: Bool
    let isBare: Bool
    let footIsAway: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 5 else { return }
        let row = ProposedViewSize(width: max(0, bounds.width - edges.leading - edges.trailing), height: nil)
        let places = MapPlaces(window: bounds.size, edges: edges, isSideways: isSideways, isBare: isBare, footIsAway: footIsAway,
                               bar: subviews[1].sizeThatFits(isSideways ? .unspecified : row),
                               chip: subviews[3].sizeThatFits(row).height, foot: subviews[4].sizeThatFits(row).height)
        for (view, place) in zip(subviews, [places.ground, places.bar, places.marks, places.chip, places.foot]) {
            view.place(at: CGPoint(x: bounds.minX + place.midX, y: bounds.minY + place.midY), anchor: .center, proposal: ProposedViewSize(place.size))
        }
    }
}

extension Typeface {
    /// Over an open map words grow by a third at most, or they would cover the
    /// map and each other. The run's own page has them all at any size.
    static func map(_ size: CGFloat, _ weight: Font.Weight = .regular, isMono: Bool = false) -> Font {
        let grown = min(1.35, UIFontMetrics(forTextStyle: .body).scaledValue(for: 100) / 100)
        return fixed(max(11, size * grown), weight, isMono: isMono)
    }
}

/// A round button on the map, or a plain one in its bar.
struct MapIcon: ButtonStyle {
    var isRaised = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.text)
            .frame(width: Theme.minTarget, height: Theme.minTarget)
            .background { if isRaised { Circle().fill(Theme.raised).stroke(Theme.rule, lineWidth: 1) } }
            .contentShape(Circle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// The one button on the map itself besides 2D and 3D.
struct FullScreenButton: View {
    @Binding var cover: MapCover

    var body: some View {
        // It would do nothing: the controls stay.
        if !cover.isAssisted {
            Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { cover.hide() }
                .buttonStyle(MapIcon())
                .accessibilityHint("Only the map. A tap on it brings the controls back")
                .accessibilityIdentifier("map-full-screen")
        }
    }
}
