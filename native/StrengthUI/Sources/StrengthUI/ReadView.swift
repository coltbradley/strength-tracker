// Loads one `Cached` read and shows it with its freshness banner. Shared by
// every analysis screen so offline and "couldn't refresh" read the same way.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct ReadView<T: Sendable, Content: View>: View {
    let reload: Int
    let timeZone: TimeZone
    let load: @Sendable () async -> Cached<T>?
    let content: (T) -> Content

    @State private var phase: Phase = .loading

    enum Phase {
        case loading
        case nothing
        case loaded(Cached<T>)
    }

    /// `reload`: change it to read again (the window's Refresh command).
    public init(
        reload: Int, timeZone: TimeZone,
        load: @escaping @Sendable () async -> Cached<T>?,
        @ViewBuilder content: @escaping (T) -> Content
    ) {
        self.reload = reload
        self.timeZone = timeZone
        self.load = load
        self.content = content
    }

    public var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .nothing:
                ContentUnavailableView("Nothing to show", systemImage: "icloud.slash", description: Text(Freshness.nothingYet))
            case .loaded(let cached):
                VStack(spacing: 0) {
                    if let text = Freshness.banner(stale: cached.stale, fetchedAt: cached.fetchedAt, timeZone: timeZone) {
                        FreshnessBanner(text: text)
                    }
                    content(cached.value)
                }
            }
        }
        .task(id: reload) {
            // What was read before is on screen at once; the answer replaces it.
            if case .loading = phase, let saved = await SavedCopy.of(load), !Task.isCancelled { phase = .loaded(saved) }
            let result = await load()
            // A refresh that replaced this one may finish first; never let
            // the older answer overwrite it.
            guard !Task.isCancelled else { return }
            phase = result.map(Phase.loaded) ?? .nothing
        }
    }
}

public struct FreshnessBanner: View {
    let text: String
    public init(text: String) { self.text = text }
    public var body: some View {
        Label(text, systemImage: "exclamationmark.icloud")
            .font(Words.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Theme.surfaceCurrent)
    }
}
#endif
