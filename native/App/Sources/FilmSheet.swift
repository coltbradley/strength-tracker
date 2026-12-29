// Asking for a film of a run, and what is seen of it while it is made.

import AVKit
import StrengthPresentation
import SwiftUI
import UIKit

struct FilmSheet: View {
    let route: RouteDrawing
    let folder: URL
    /// The 3D view's, when there is one; else the film builds its own.
    var base: SceneBase?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    /// The 3D view's look, whichever map is open.
    @AppStorage(MapChoice.look) private var look = MapLook.standard
    @State private var film = FilmExporter.shared
    /// On each time: leaving the ends in is a choice for one film.
    @State private var hidesEnds = true

    private var isThisRun: Bool { film.activity == route.card?.activity }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s9) {
                    switch film.stage {
                    case .none, .failed:
                        ask
                    default:
                        if !isThisRun { Text(isReady ? FilmText.otherReady : FilmText.other) }
                        FilmProgress()
                        if isThisRun, film.stage != .joining, !isReady { Text(FilmText.goOn).foregroundStyle(Theme.textDim) }
                    }
                }
                .font(Typeface.sans(16))
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.gutter)
            }
            .background(Theme.paper)
            .navigationTitle(FilmText.share)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() }.accessibilityIdentifier("film-close") } }
        }
        .presentationDetents([.medium, .large])
    }

    private var isReady: Bool {
        if case .ready = film.stage { return true }
        return false
    }

    @ViewBuilder private var ask: some View {
        Text(FilmText.about(FilmExporter.seconds(route), skis: !route.legs.isEmpty))
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Toggle(FilmText.hide, isOn: $hidesEnds)
                .font(Typeface.sans(16, .bold))
                .frame(minHeight: Theme.minTarget)
                .tint(Theme.accent)
                .accessibilityIdentifier("film-hide-ends")
            Text(FilmText.hideMore).foregroundStyle(Theme.textDim)
        }
        if film.stage == .failed { Text(FilmText.failed).foregroundStyle(Theme.danger) }
        Button(FilmText.make) {
            film.start(route, folder: folder, base: base, look: look, isDark: scheme == .dark, hidesEnds: hidesEnds)
        }
        .buttonStyle(PrimaryButtonStyle())
        .accessibilityIdentifier("film-make")
    }
}

/// A finished film to look at.
struct SharedFilm: Identifiable {
    let url: URL
    var id: URL { url }
}

extension View {
    /// The film to play, share or delete.
    func filmViewer(_ film: Binding<SharedFilm?>) -> some View {
        sheet(item: film) { shown in
            FilmViewer(url: shown.url) {
                film.wrappedValue = nil
                // Sent, saved or not wanted: the copy here has done its work.
                FilmExporter.shared.clear()
            }
        }
    }
}

/// How far the film is, a way to stop it, and the film once it is there. The
/// same in the sheet and, small, over the rest of the app.
struct FilmProgress: View {
    /// Over the pages a finished film is put away, not deleted.
    var isChip = false
    @State private var film = FilmExporter.shared
    @State private var sharing: SharedFilm?

    var body: some View {
        HStack(spacing: Tokens.s4) {
            if case .ready(let url) = film.stage {
                Button { sharing = SharedFilm(url: url) } label: {
                    Label(FilmText.ready, systemImage: "play.fill")
                        .font(Typeface.sans(16, .bold))
                        .padding(.horizontal, Tokens.s4)
                        .frame(minHeight: Theme.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("film-ready")
            } else {
                if let share {
                    ProgressView(value: share).progressViewStyle(.linear).tint(Theme.accent).frame(width: 56).accessibilityHidden(true)
                }
                Text(words)
                    .font(Typeface.sans(16, .bold))
                    .monospacedDigit()
                    .frame(minHeight: Theme.minTarget)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityValue(film.fault ?? "")
                    .accessibilityIdentifier("film-progress")
            }
            Button { if isChip, isReady { film.putAway() } else { film.clear() } } label: {
                Image(systemName: "xmark")
                    .frame(width: Theme.minTarget, height: Theme.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(film.stage == .failed || (isChip && isReady) ? "Put away" : isReady ? FilmText.delete : "Cancel film")
            .accessibilityIdentifier("film-cancel")
        }
        .foregroundStyle(Theme.text)
        .filmViewer($sharing)
    }

    /// Full while the pieces become one film.
    private var share: Double? {
        switch film.stage {
        case .making(let share): share
        case .joining: 1
        default: nil
        }
    }

    private var isReady: Bool {
        if case .ready = film.stage { return true }
        return false
    }

    private var words: String {
        switch film.stage {
        case .making(let share): FilmText.making(share)
        case .waiting(let why): FilmText.waiting(why)
        case .joining: FilmText.joining
        case .failed: FilmText.failed
        case .none, .ready: ""
        }
    }
}

/// Over the app's screens while a film is made, and after a failure until it
/// is put away. "Film ready" leaves by itself (`FilmChipStay`): from then on
/// the film is on the page of its run or ski day.
struct FilmChip: View {
    @State private var film = FilmExporter.shared
    @State private var sight = ChipSight()
    @GestureState private var isTouched = false

    var body: some View {
        if film.stage != .none, !film.isPutAway {
            FilmProgress(isChip: true)
                .padding(.leading, Tokens.s8)
                .background(Theme.raised, in: Capsule())
                .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
                .padding(Tokens.s4)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("film-chip")
                .background(ChipSightView(sight: sight).accessibilityHidden(true))
                .simultaneousGesture(DragGesture(minimumDistance: 0).updating($isTouched) { _, touched, _ in touched = true })
                .onChange(of: isTouched) { _, now in sight.isTouched = now }
                .task(id: film.isReady) { await leaveOnceSeen() }
        }
    }

    private func leaveOnceSeen() async {
        guard film.isReady else { return }
        var stay = FilmChipStay()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if stay.passed(0.25, isInSight: sight.isInSight, isTouched: sight.isTouched,
                           isReadAloud: UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning) {
                film.putAway()
                return
            }
        }
    }
}

/// Whether a person can see the chip now: not under a sheet, nor with the app left.
@MainActor private final class ChipSight {
    weak var view: UIView?
    var isTouched = false

    var isInSight: Bool {
        guard let view, view.window != nil, UIApplication.shared.applicationState == .active else { return false }
        var next = view.next
        while let responder = next {
            if let page = responder as? UIViewController { return page.presentedViewController == nil }
            next = responder.next
        }
        return true
    }
}

private struct ChipSightView: UIViewRepresentable {
    let sight: ChipSight

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        sight.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

extension View {
    /// The film's sheet, the film and the page of a still picture, for a map of any kind: put up by `askForFilm`.
    @ViewBuilder func makesFilms(of route: RouteDrawing?, in folder: URL, _ asks: TerrainAsks) -> some View {
        @Bindable var asks = asks
        if let route {
            sheet(isPresented: $asks.filming) { FilmSheet(route: route, folder: folder, base: asks.base) }
                .filmViewer($asks.film)
                .makesPictures(of: route, in: folder, asks)
        } else {
            self
        }
    }
}

/// A film of this run or ski day, on its own page: to make, or ready to play.
/// Nothing where this phone has no heights to make it from.
struct FilmHere: View {
    let route: RouteDrawing
    let folder: URL
    @State private var film = FilmExporter.shared
    @State private var asks = TerrainAsks()

    var body: some View {
        if let card = route.card, FilmExporter.canFilm(in: folder) {
            let isReady = film.film(of: card.activity) != nil
            Button { asks.askForFilm(card) } label: { Label(isReady ? FilmText.ready : FilmText.ask, systemImage: isReady ? "play.fill" : "film") }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("film-here")
                .sheet(isPresented: $asks.filming) { FilmSheet(route: route, folder: folder, base: asks.base) }
                .filmViewer($asks.film)
        }
    }
}

/// The film itself, to play and drag through before it goes anywhere.
private struct FilmViewer: View {
    let url: URL
    /// The film is sent or not wanted.
    let done: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var isSharing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: Tokens.s8) {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Not up under the bar: its title is dark by day.
                    .background(Color.black, ignoresSafeAreaEdges: [])
                    .accessibilityIdentifier("film-player")
                Button(FilmText.share) {
                    player?.pause()
                    isSharing = true
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("film-share")
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, Tokens.s8)
            }
            .background(Theme.paper)
            .navigationTitle(FilmText.film)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(FilmText.delete, role: .destructive, action: done).accessibilityIdentifier("film-delete") }
                ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() }.accessibilityIdentifier("film-viewer-close") }
            }
        }
        .onAppear {
            guard player == nil else { return }
            let made = AVPlayer(url: url)
            player = made
            made.play()
        }
        .onDisappear { player?.pause() }
        .sheet(isPresented: $isSharing) {
            ShareFilm(url: url) { sent in
                isSharing = false
                if sent { done() }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

private struct ShareFilm: UIViewControllerRepresentable {
    let url: URL
    let finished: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, _ in finished(completed) }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
