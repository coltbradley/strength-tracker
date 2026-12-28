// The app's look lives with the shared screens (StrengthUI/Sources/StrengthStyle),
// so both draw alike. Exported here, every file of the app has it.
@_exported import StrengthStyle
import SwiftUI

/// A form in the app's look: rows as cards on the paper, not the system's grey.
struct FormPage<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form { Group { content() }.listRowBackground(Theme.card) }
            .scrollContentBackground(.hidden)
            .background(Theme.paper.ignoresSafeArea())
            .font(Words.body)
    }
}

/// A form section's name: the app's eyebrow.
struct FormHead: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).eyebrow(weight: .bold) }
}

/// What a form section explains under its rows.
struct FormFoot<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content().font(Words.note).foregroundStyle(Theme.textDim) }
}

extension Section where Parent == FormHead, Content: View, Footer == EmptyView {
    init(titled title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { FormHead(title) })
    }
}
