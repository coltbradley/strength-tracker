// A finished session as one still picture (SessionPicture has its words),
// shown as it will be sent, then handed to the system's share sheet, as a
// run's film is. Drawn here on the phone and kept nowhere.

import StrengthPresentation
import SwiftUI

struct SharedSession: Identifiable {
    let picture: SessionPicture
    let bar: PlateLoadout?
    var id: String { picture.title + picture.day }
}

struct SessionPictureSheet: View {
    let shared: SharedSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var phoneScheme
    /// nil until changed: the phone's own.
    @State private var chosen: ColorScheme?
    @State private var drawn: UIImage?
    @State private var file: ExportFile?
    @State private var hasFailed = false

    private var scheme: ColorScheme { chosen ?? phoneScheme }

    /// What the picture is drawn from; it is drawn again when any of it changes.
    private struct Source: Equatable {
        var scheme: ColorScheme
        var picture: SessionPicture
        var bar: String?
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Tokens.s8) {
                    preview
                    Picker("Picture", selection: Binding(get: { scheme }, set: { chosen = $0 })) {
                        Text("Light").tag(ColorScheme.light)
                        Text("Dark").tag(ColorScheme.dark)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("picture-scheme")
                    Text("Your notes and ratings are not on it.").font(Words.note).foregroundStyle(Theme.textDim)
                    if hasFailed { Text("The picture could not be made. Try again.").font(Words.note).foregroundStyle(Theme.danger) }
                }
                .padding(Theme.gutter)
            }
            .safeAreaInset(edge: .bottom) {
                Button("Share picture", action: share)
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                    .disabled(drawn == nil)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.vertical, Tokens.s6)
                    .background(Theme.paper)
                    .accessibilityIdentifier("picture-share")
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Share picture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("picture-close") } }
        }
        .task(id: Source(scheme: scheme, picture: shared.picture, bar: shared.bar?.text)) { draw() }
        .sheet(item: $file, onDismiss: clear) { file in
            ShareSheet(items: [file.url]) { self.file = nil }
                .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let drawn {
            Image(uiImage: drawn).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: Tokens.rCard))
                .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.rule, lineWidth: 1))
                .accessibilityLabel(shared.picture.spoken)
                .accessibilityIdentifier("session-picture")
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 320)
        }
    }

    private func draw() {
        let renderer = ImageRenderer(content: SessionPictureView(picture: shared.picture, bar: shared.bar).environment(\.colorScheme, scheme))
        renderer.scale = 3
        renderer.isOpaque = true
        drawn = renderer.uiImage
        hasFailed = drawn == nil
    }

    private var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("session-picture", isDirectory: true) }

    private func share() {
        guard let data = drawn?.pngData() else { return }
        do {
            clear()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(shared.picture.fileName)
            try data.write(to: url, options: .completeFileProtectionUnlessOpen)
            hasFailed = false
            file = ExportFile(url: url)
        } catch {
            hasFailed = true
        }
    }

    /// Sent, saved or thought better of: nothing is left behind.
    private func clear() { try? FileManager.default.removeItem(at: folder) }
}

/// The picture itself. Fixed sizes: it is the same whatever the phone's text size.
struct SessionPictureView: View {
    let picture: SessionPicture
    let bar: PlateLoadout?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            if let bar {
                // A long stack is drawn smaller, so the bar stays inside the margins.
                PlateDrawing(loadout: bar, scale: bar.plates.count > 4 ? 0.9 : 1.25, barLength: 96)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 28)
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(picture.lifts) { lift($0) }
                if let more = picture.more { Text(more).font(Typeface.fixed(14)).foregroundStyle(Theme.textDim) }
            }
            .padding(.top, 28)
            Spacer(minLength: 0)
        }
        .padding(28)
        // Four by five at least, and as tall as the session asks for.
        .frame(width: 400, alignment: .topLeading)
        .frame(minHeight: 500, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.paper)
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text([picture.day, picture.time].compactMap { $0 }.joined(separator: " · "))
                .font(Typeface.fixed(13, .bold, isMono: true)).textCase(.uppercase).tracking(1)
                .foregroundStyle(Theme.accent)
            Text(picture.title).font(Typeface.fixed(34, .black)).tracking(34 * Tokens.trackTight)
                .foregroundStyle(Theme.text).lineLimit(3)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func lift(_ l: SessionPicture.Lift) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l.name).font(Typeface.fixed(14)).foregroundStyle(Theme.textDim).lineLimit(1)
            Text(l.sets).font(Typeface.fixed(19, .bold)).foregroundStyle(Theme.text)
            if let best = l.best { Text(best).font(Typeface.fixed(14, .bold)).foregroundStyle(Theme.accent) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
