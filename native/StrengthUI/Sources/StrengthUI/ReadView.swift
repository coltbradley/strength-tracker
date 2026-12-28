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
    let keepsLast: Bool
    let load: @Sendable () async -> Cached<T>?
    let content: (T) -> Content

    @State private var phase: Phase = .loading
    /// The names (`GivenNames`) that what is shown was made with.
    @State private var named = GivenNames.revision

    private struct Asked: Equatable { var reload: Int, names: Int }

    enum Phase {
        case loading
        case nothing
        case loaded(Cached<T>)
    }

    /// `reload`: change it to read again (the window's Refresh command).
    /// `keepsLast`: when there is no answer at all, what is shown stays, said to be old.
    /// Only for a list that grows: anything asked for by id or date would stand under the wrong name.
    public init(
        reload: Int, timeZone: TimeZone, keepsLast: Bool = false,
        load: @escaping @Sendable () async -> Cached<T>?,
        @ViewBuilder content: @escaping (T) -> Content
    ) {
        self.reload = reload
        self.timeZone = timeZone
        self.keepsLast = keepsLast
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
        // A new name for a run or a workout: made again with it, from the saved copy first.
        .task(id: Asked(reload: reload, names: GivenNames.revision)) {
            // What was read before is on screen at once; the answer replaces it.
            let names = GivenNames.revision
            var showsSaved = names != named
            if case .loading = phase { showsSaved = true }
            named = names
            if showsSaved, let saved = await SavedCopy.of(load), !Task.isCancelled { phase = .loaded(saved) }
            let result = await load()
            // A refresh that replaced this one may finish first; never let
            // the older answer overwrite it.
            guard !Task.isCancelled else { return }
            if result == nil, keepsLast, case .loaded(var last) = phase {
                last.stale = last.stale ?? .offline
                phase = .loaded(last)
            } else {
                phase = result.map(Phase.loaded) ?? .nothing
            }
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
