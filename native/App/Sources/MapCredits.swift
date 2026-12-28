// Beside every map: whose it is, and what is said while it is on its way.
// Shared with the Mac app.

import StrengthPresentation
import StrengthStyle
import StrengthUI
import SwiftUI

/// Under the plain line while its map is on its way, or when it could not come.
struct AreaOffer: View {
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

extension Notification.Name {
    /// A finger moved an open map.
    static let mapMoved = Notification.Name("map-moved")
}

/// As small as OpenStreetMap's licence allows: its name is read without a tap,
/// and after five seconds or the map's first move only the ⓘ is left. A tap
/// names every source.
struct MapCredits: View {
    let folder: URL
    @State private var isShort = false
    @State private var reading = false

    var body: some View {
        Button { reading = true } label: {
            HStack(spacing: 3) {
                if !isShort { Text(MapCredit.short) }
                Image(systemName: "info.circle")
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .background(Theme.raised.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
            .padding(2)
            .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget, alignment: .bottomTrailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { shorten() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .mapMoved)) { _ in shorten() }
        .accessibilityLabel(MapCredit.short)
        .accessibilityHint("Names everyone the map comes from")
        .accessibilityIdentifier("map-credits")
        .sheet(isPresented: $reading) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: Tokens.s6) {
                        MapCreditList()
                        if SkiGround.file(in: folder) != nil { SkiCreditView() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.gutter)
                }
                .background(Theme.paper)
                .navigationTitle("Map credits")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { reading = false } } }
                #else
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { reading = false } } }
                #endif
            }
            #if os(iOS)
            .presentationDetents([.medium])
            #else
            .frame(width: 480, height: 420)
            #endif
        }
    }

    private func shorten() { withAnimation(.easeOut(duration: 0.3)) { isShort = true } }
}

private struct MapCreditList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(MapCredit.words).font(Words.small).foregroundStyle(Theme.textDim).fixedSize(horizontal: false, vertical: true)
            ForEach(MapCredit.links, id: \.url) { link in
                Link(link.title, destination: link.url).font(Words.plain).frame(minHeight: Theme.minTarget)
            }
        }
    }
}
