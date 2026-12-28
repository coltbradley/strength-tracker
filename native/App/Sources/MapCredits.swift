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
    }

    private func words(_ more: String) -> some View {
        Text("© OpenStreetMap contributors · Protomaps · Mapterhorn" + more)
            .font(.system(size: 11))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Theme.raised.opacity(0.85), ignoresSafeAreaEdges: [])
    }
}
