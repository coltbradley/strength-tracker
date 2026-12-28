// How far back a page looks, chosen the same way on every one (`LookBack`).

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthStyle
import SwiftUI

/// `range` is the page's `@AppStorage(page.key)`, beginning with `page.start`.
struct LookBackPicker: View {
    @Binding var range: LookBack
    let page: LookBack.Page
    @Environment(\.dynamicTypeSize) private var size

    init(_ page: LookBack.Page, range: Binding<LookBack>) {
        self.page = page
        _range = range
    }

    var body: some View {
        // The names have no room side by side in the largest type.
        if size.isAccessibilitySize {
            picker.pickerStyle(.menu).tint(Theme.accent).fingerHeight()
        } else {
            picker.pickerStyle(.segmented).labelsHidden().fingerHeight()
        }
    }

    private var picker: some View {
        Picker("How far back", selection: $range) {
            ForEach(page.choices) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier(page.key)
    }
}

/// Always in reach, over the page.
struct LookBackBar: View {
    let page: LookBack.Page
    @Binding var range: LookBack
    let progress: FitnessProgress
    @Environment(\.screenColors) private var colors

    var body: some View {
        VStack(spacing: 0) {
            LookBackPicker(page, range: $range)
                .frame(maxWidth: 560, minHeight: 44)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            if let text = progress.text { NoteText(text).padding(.horizontal, 16).padding(.bottom, 6) }
            Divider()
        }
        .frame(maxWidth: .infinity)
        .background(colors?.page ?? Theme.paper)
    }
}
#endif
