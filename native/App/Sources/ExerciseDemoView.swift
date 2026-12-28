// How a movement is done: its pictures played as a loop, and its steps. The
// library, a workout's demo sheet and the exercise picker all show these.

import CoreBridge
import StrengthSync
import SwiftUI

/// What there is to watch. A clip (GIF or MP4) would be one more case here and
/// one in `ExerciseMotion`; nothing that shows a demo would change.
enum DemoMedia: Equatable {
    case photos([URL])
}

extension ExerciseDemo {
    /// nil: nothing to watch.
    var media: DemoMedia? { photos.isEmpty ? nil : .photos(photos) }
}

struct ExerciseMotion: View {
    let media: DemoMedia
    let name: String

    var body: some View {
        switch media {
        case .photos(let urls): DemoPhotos(urls: urls, name: name).id(urls)
        }
    }
}

/// The photos, fetched each time and never stored.
private struct DemoPhotos: View {
    let urls: [URL]
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var images: [Int: UIImage] = [:]
    @State private var read = false

    nonisolated private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    var body: some View {
        Group {
            if !read {
                RoundedRectangle(cornerRadius: Tokens.rCard).fill(Theme.key)
                    .aspectRatio(1.5, contentMode: .fit)
                    .overlay { ProgressView() }
            } else if images.isEmpty {
                Text("The pictures need a connection.").font(Words.note).foregroundStyle(Theme.textDim)
            } else if reduceMotion || images.count < urls.count || urls.count < 2 {
                stills
            } else {
                DemoLoopView(images: urls.indices.compactMap { images[$0] }, name: name)
            }
        }
        .task { await load() }
    }

    /// Side by side, still.
    private var stills: some View {
        HStack(alignment: .top, spacing: Tokens.s4) {
            ForEach(images.keys.sorted(), id: \.self) { i in
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Image(uiImage: images[i] ?? UIImage()).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Tokens.rCard))
                        .accessibilityLabel(DemoLoop.spoken(name, i, of: urls.count))
                    if urls.count > 1 {
                        Text(DemoLoop.title(i, of: urls.count)).font(Words.noteStrong).foregroundStyle(Theme.textDim).accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private func load() async {
        guard !read else { return }
        await withTaskGroup(of: (Int, UIImage?).self) { group in
            for (i, url) in urls.enumerated() {
                group.addTask { (i, await Self.fetch(url)) }
            }
            for await (i, image) in group { images[i] = image }
        }
        if !Task.isCancelled { read = true }
    }

    nonisolated private static func fetch(_ url: URL) async -> UIImage? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data) else { return nil }
        return await image.byPreparingForDisplay() ?? image
    }
}

/// Start and end, one fading into the other. A tap or a drag holds one.
private struct DemoLoopView: View {
    let images: [UIImage]
    let name: String
    @State private var loop: DemoLoop

    init(images: [UIImage], name: String) {
        self.images = images
        self.name = name
        _loop = State(initialValue: DemoLoop(count: images.count))
    }

    var body: some View {
        VStack(spacing: Tokens.s4) {
            picture
            keys
        }
        .task(id: loop.isPlaying) {
            while loop.isPlaying {
                do { try await Task.sleep(for: .seconds(DemoLoop.secondsEach)) } catch { return }
                loop.step()
            }
        }
    }

    private var picture: some View {
        ZStack {
            ForEach(images.indices, id: \.self) { i in
                // Each lies over the one before, so a fade never shows the page through it.
                Image(uiImage: images[i]).resizable().scaledToFit().opacity(i <= loop.position ? 1 : 0)
            }
        }
        .animation(.easeInOut(duration: DemoLoop.fadeSeconds), value: loop.position)
        .clipShape(RoundedRectangle(cornerRadius: Tokens.rCard))
        .contentShape(Rectangle())
        .onTapGesture { loop.tap() }
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            loop.drag(across: Double(drag.translation.width), down: Double(drag.translation.height))
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(loop.isPlaying ? "\(name), playing" : DemoLoop.spoken(name, loop.position, of: images.count))
        .accessibilityAddTraits(.isImage)
    }

    private var keys: some View {
        HStack(spacing: Tokens.s4) {
            ForEach(images.indices, id: \.self) { i in
                Button(DemoLoop.title(i, of: images.count)) { loop.hold(i) }
                    .buttonStyle(KeyButtonStyle(selected: loop.isHeld(i), height: Theme.minTarget))
                    .accessibilityAddTraits(loop.isHeld(i) ? .isSelected : [])
            }
            Button { loop.playOrPause() } label: { Image(systemName: loop.isPlaying ? "pause.fill" : "play.fill") }
                .buttonStyle(KeyButtonStyle(height: Theme.minTarget))
                .frame(width: 72)
                .accessibilityLabel(loop.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("demo-play")
        }
    }
}

/// The steps, short first; every word the library has is a tap away.
struct ExerciseStepsView: View {
    let steps: ExerciseSteps
    @State private var isWhole = false

    var body: some View {
        let shown = isWhole ? steps.whole : steps.short
        VStack(alignment: .leading, spacing: Tokens.s6) {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                    Text("\(i + 1)").font(Typeface.mono(15)).foregroundStyle(Theme.textDim)
                    Text(step).font(Words.body).foregroundStyle(Theme.text)
                }
                .accessibilityElement(children: .combine)
            }
            if steps.isShortened {
                Button(isWhole ? "Shorter steps" : "Full steps") { isWhole.toggle() }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("demo-full-steps")
            }
        }
    }
}

/// How one movement is done, over a workout or a list.
struct ExerciseDemoSheet: View {
    struct Target: Identifiable {
        let id: String, name: String
    }
    let account: Account
    let target: Target
    @Environment(\.dismiss) private var dismiss
    @State private var demo: ExerciseDemo?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    if let demo { content(demo) }
                    else if failed { note("Couldn’t load the demo. It needs a connection the first time; after that the steps stay on this phone.") }
                    else { ProgressView().frame(maxWidth: .infinity) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.gutter)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(target.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("demo-done") }
            }
            .task {
                demo = await account.reads.exerciseDemo(id: target.id)?.value
                failed = demo == nil
            }
        }
    }

    @ViewBuilder
    private func content(_ demo: ExerciseDemo) -> some View {
        let steps = ExerciseSteps(demo.instructions)
        if let media = demo.media { ExerciseMotion(media: media, name: target.name) }
        if !steps.whole.isEmpty { ExerciseStepsView(steps: steps) }
        if demo.media == nil, steps.whole.isEmpty { note("No pictures or steps for this one yet.") }
    }

    private func note(_ s: String) -> some View { Text(s).font(Words.body).foregroundStyle(Theme.textDim) }
}
