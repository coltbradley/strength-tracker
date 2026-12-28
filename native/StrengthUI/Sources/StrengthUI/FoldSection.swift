// A section that opens and closes: the one header for it, used on every page
// (decision 2026-12-28). Closed, it says what it holds and builds none of it.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthStyle
import SwiftUI

/// The whole header is the button: the name, the line while closed, the chevron.
public struct FoldHeader: View {
    public enum Face {
        /// The name of a card.
        case card
        /// The name of a lift's card on a session's page.
        case lift
        /// An uppercase label inside a card.
        case label
        /// More of what a card shows, like "All muscles".
        case row
    }

    let title: String
    let line: String?
    let isOpen: Bool
    let face: Face
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ title: String, line: String? = nil, isOpen: Bool, face: Face, toggle: @escaping () -> Void) {
        self.title = title
        self.line = line
        self.isOpen = isOpen
        self.face = face
        self.toggle = toggle
    }

    public var body: some View {
        Button(action: toggle) {
            HStack(spacing: Tokens.s4) {
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    name
                    if !isOpen, let line { Text(line).font(Words.note).foregroundStyle(Theme.textDim) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").foregroundStyle(Theme.textDim)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isOpen)
            }
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(title)
        .accessibilityValue(isOpen ? "Expanded" : ["Collapsed", line].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder var name: some View {
        switch face {
        case .card: Text(title).font(Words.heading).foregroundStyle(Theme.text)
        case .lift: Text(title).font(Words.strong).foregroundStyle(Theme.text)
        case .label: Text(title).eyebrow(size: 13)
        case .row: Text(title).font(Words.plainStrong).foregroundStyle(Theme.accent)
        }
    }
}

/// A part of a card. Its content is built only while it is open. `fold` keeps
/// the choice on this device; without one it starts closed each time.
public struct FoldSection<Content: View>: View {
    let title: String
    let line: String?
    let fold: Fold?
    let face: FoldHeader.Face
    let content: () -> Content
    @AppStorage(Folds.key) private var stored = ""
    @State private var isOpenHere = false

    public init(_ title: String, line: String?, fold: Fold?, face: FoldHeader.Face = .row, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.line = line
        self.fold = fold
        self.face = face
        self.content = content
    }

    public var body: some View {
        let isOpen = fold.map { Folds.isOpen($0, in: stored) } ?? isOpenHere
        FoldHeader(title, line: line, isOpen: isOpen, face: face) {
            if let fold { stored = Folds.setting(fold, open: !isOpen, in: stored) } else { isOpenHere.toggle() }
        }
        .accessibilityIdentifier(fold.map { "fold-\($0.id)" } ?? "fold")
        if isOpen { content() }
    }
}

/// A `CardFrame` that can be closed. It hands its content whether it is open:
/// a card that reads for itself keeps its read, and says its sentence, or that
/// the read failed, while closed. `fold` nil is a card that is always open.
struct FoldCard<Content: View>: View {
    let title: String
    let fold: Fold?
    var line: String?
    @ViewBuilder let content: (Bool) -> Content
    @AppStorage(Folds.key) private var stored = ""

    var body: some View {
        if let fold {
            let isOpen = Folds.isOpen(fold, in: stored)
            VStack(alignment: .leading, spacing: 10) {
                // A finger's height, without moving the name from where every card has it.
                FoldHeader(title, line: line, isOpen: isOpen, face: .card) { set(fold, !isOpen) }
                    .accessibilityIdentifier("fold-\(fold.id)")
                    .padding(.vertical, -Self.reach)
                VStack(alignment: .leading, spacing: 10) { content(isOpen) }
                    .contentShape(Rectangle())
                    // Closed, a finger on the sentence opens the card too.
                    .gesture(TapGesture().onEnded { set(fold, true) }, including: isOpen ? .subviews : .gesture)
            }
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .screenCard()
        } else {
            CardFrame(title: title) { content(true) }
        }
    }

    private func set(_ fold: Fold, _ open: Bool) { stored = Folds.setting(fold, open: open, in: stored) }

    #if os(macOS)
    static var reach: CGFloat { 2 }
    #else
    static var reach: CGFloat { 9 }
    #endif
}

/// What a closed card says.
struct FoldLine: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Words.plain).foregroundStyle(Theme.textDim).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
