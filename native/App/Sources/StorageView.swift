// "Saved on this phone": what can be fetched or made again, with its size and a
// way to remove it. The words, the sums and what may go are in PhoneStorage.
// The log, the plan and the settings have no way out of here.

import StrengthPresentation
import StrengthReads
import StrengthStore
import SwiftUI

@MainActor @Observable
final class StorageModel {
    /// Nil until it was added up once.
    private(set) var found: PhoneStorage?
    private(set) var isFreeing = false
    private(set) var problem: String?
    @ObservationIgnored private var turn = 0

    private struct Place: Sendable {
        var map: PhoneStorage.Map
        var folders: [URL]
        /// Touched each time a run there is opened.
        var used: [URL] = []
    }

    /// The files are read off the main thread; a later answer wins.
    func measure() async {
        turn += 1
        let mine = turn, places = places(), zone = TimeZone.current
        let film = FilmExporter.folder, pictures = SkiPictures.folder, reads = RunReads.folder, all = AppModel.dataDirectory
        let isFilming = busy(.film), isPainting = busy(.skiPictures)
        let now = await Task.detached(priority: .userInitiated) { () -> PhoneStorage in
            let maps = places.map { Self.measured($0, zone) }
            let parts: [PhoneStorage.Part] = [
                .init(kind: .skiPictures, bytes: FileRoom.bytes(pictures), busy: isPainting),
                .init(kind: .film, bytes: FileRoom.bytes(film), busy: isFilming),
                .init(kind: .reads, bytes: FileRoom.bytes(reads)),
            ]
            return PhoneStorage(maps: maps.filter { $0.bytes > 0 }, parts: parts, kept: FileRoom.bytes(all, except: [film, reads]))
        }.value
        if mine == turn { found = now }
    }

    private nonisolated static func measured(_ place: Place, _ zone: TimeZone) -> PhoneStorage.Map {
        var map = place.map
        map.bytes = place.folders.reduce(0) { $0 + FileRoom.bytes($1) }
        let days = place.used.compactMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        map.lastOpened = days.max().map { Dates.localDate($0, zone) }
        return map
    }

    private func places() -> [Place] {
        let packs = MapPacks.shared
        let listed = packs.regions.map { region -> Place in
            let folders = [packs.place(region)]
            var why = inUse(folders)
            if case .downloading = packs.states[region.id] { why = .downloading }
            return Place(map: .init(id: region.id, name: region.name, bytes: 0, busy: why), folders: folders)
        }
        let made = MapAreas.shared.saved.map { area -> Place in
            let name = PhoneStorage.mapName(area.name, bbox: area.bbox), why = area.isGrowing ? .downloading : inUse(area.folders)
            return Place(map: .init(id: area.id, name: name, bytes: 0, busy: why), folders: area.folders, used: area.used)
        }
        return listed + made
    }

    private func inUse(_ folders: [URL]) -> PhoneStorage.Busy? {
        func holds(_ map: URL) -> Bool { folders.contains { map.path == $0.path || map.path.hasPrefix($0.path + "/") } }
        if MapPacks.shared.open.keys.contains(where: holds) { return .open }
        if let map = FilmExporter.shared.map, holds(map) { return .filming }
        return nil
    }

    private func busy(_ kind: PhoneStorage.Kind) -> PhoneStorage.Busy? {
        switch kind {
        case .skiPictures: SkiPictures.shared.isPainting ? .making : nil
        // Files of a film that is not ready are one that goes on.
        case .film: FilmExporter.shared.isReady ? nil : .making
        case .reads: nil
        }
    }

    /// Asked again whether each may go: the page can be older than the phone.
    func remove(maps ids: [String], _ kinds: [PhoneStorage.Kind] = []) async {
        guard !isFreeing else { return }
        isFreeing = true
        // Gone from the page at once; what could not go is back after the count.
        found = found?.without(maps: ids, kinds)
        var isWhole = true
        for place in places() where ids.contains(place.map.id) && place.map.busy == nil {
            if !removeMap(place.map.id) { isWhole = false }
        }
        for kind in kinds where busy(kind) == nil {
            if await !remove(kind) { isWhole = false }
        }
        await measure()
        problem = isWhole ? nil : PhoneStorage.failed
        isFreeing = false
    }

    private func removeMap(_ id: String) -> Bool {
        let packs = MapPacks.shared
        guard let region = packs.regions.first(where: { $0.id == id }) else {
            return (try? MapAreas.shared.free(id)) != nil
        }
        packs.remove(region)
        if case .failed = packs.states[id] { return false }
        return true
    }

    private func remove(_ kind: PhoneStorage.Kind) async -> Bool {
        switch kind {
        case .film:
            FilmExporter.shared.clear()
            return !FileManager.default.fileExists(atPath: FilmExporter.folder.path)
        case .skiPictures:
            return await Task.detached { (try? SkiPictures.removeFiles()) != nil }.value
        case .reads:
            return await Task.detached { (try? RunReads.cache.removeEntries()) != nil }.value
        }
    }
}

extension View {
    /// The map in `folder` is not removed while this is on show.
    func keepsMap(_ folder: URL) -> some View {
        task(id: folder) { await MapPacks.shared.keep(folder) }
    }
}

struct StorageSettingsSection: View {
    let storage: StorageModel

    var body: some View {
        Section(titled: "Storage") {
            NavigationLink { StorageView(storage: storage) } label: {
                LabeledContent(PhoneStorage.title, value: storage.found.map { PhoneStorage.size($0.total) } ?? "…")
            }
            .accessibilityIdentifier("settings-storage")
            .task { await storage.measure() }
        }
    }
}

struct StorageView: View {
    let storage: StorageModel
    @Environment(AppModel.self) private var model
    @State private var confirmsAll = false
    @State private var confirmsMaps = false

    var body: some View {
        FormPage {
            lead
            if let found = storage.found {
                if !found.maps.isEmpty { maps(found) }
                if !found.parts.isEmpty { parts(found) }
            }
            kept
        }
        .navigationTitle(PhoneStorage.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await storage.measure() }
    }

    private var lead: some View {
        Section {
            VStack(alignment: .leading, spacing: Tokens.s2) {
                Text(storage.found.map { PhoneStorage.size($0.total) } ?? "…").font(Words.figure).foregroundStyle(Theme.text)
                    .accessibilityLabel(storage.found.map { "\(PhoneStorage.size($0.total)) saved" } ?? "Adding it up")
                    .accessibilityIdentifier("storage-total")
                if let problem = storage.problem { Text(problem).font(Words.plain).foregroundStyle(Theme.danger) }
            }
            Button(freeTitle) { confirmsAll = true }
                .disabled(canFree == 0 || storage.isFreeing)
                .accessibilityIdentifier("storage-free")
                .confirmationDialog("\(freeTitle)?", isPresented: $confirmsAll, titleVisibility: .visible) {
                    Button("Free up space", role: .destructive) { freeAll() }
                } message: { Text(PhoneStorage.freeAfter) }
        }
    }

    private var canFree: Int64 { storage.found?.canFree ?? 0 }
    private var freeTitle: String { canFree == 0 ? "Free up space" : "Free up \(PhoneStorage.size(canFree))" }

    private func freeAll() {
        guard let found = storage.found else { return }
        let ids = found.freeMaps.map(\.id), kinds = found.freeParts.map(\.kind)
        Task { await storage.remove(maps: ids, kinds) }
    }

    private func maps(_ found: PhoneStorage) -> some View {
        let today = AppModel.today()
        return Section {
            ForEach(found.maps) { map in
                StorageRow(name: map.name, bytes: map.bytes, detail: map.detail(today: today), canGo: map.busy == nil) {
                    Task { await storage.remove(maps: [map.id]) }
                }
            }
            if found.freeMaps.count > 1 {
                Button("Remove all maps", role: .destructive) { confirmsMaps = true }
                    .disabled(storage.isFreeing)
                    .accessibilityIdentifier("storage-remove-maps")
                    .confirmationDialog("Remove all maps?", isPresented: $confirmsMaps, titleVisibility: .visible) {
                        Button("Remove all maps", role: .destructive) {
                            let ids = found.freeMaps.map(\.id)
                            Task { await storage.remove(maps: ids) }
                        }
                    } message: { Text(PhoneStorage.mapsAfter) }
            }
        } header: { FormHead("Maps") } footer: { FormFoot {
            Text("Swipe to remove one. \(PhoneStorage.mapsAfter) \(PhoneStorage.limit(MapAreas.most))")
        } }
    }

    private func parts(_ found: PhoneStorage) -> some View {
        Section {
            ForEach(found.parts) { part in
                StorageRow(name: part.kind.name, bytes: part.bytes, detail: part.detail, canGo: part.busy == nil) {
                    Task { await storage.remove(maps: [], [part.kind]) }
                }
            }
        } header: { FormHead("Pictures and reading") } footer: { FormFoot { Text("Swipe to remove one.") } }
    }

    private var kept: some View {
        let changes = model.counts.pending + model.counts.dead + model.counts.held
        let files = model.activityFiles.items.filter(\.isWaiting).count
        return Section {
            LabeledContent("Workouts, plan and settings", value: storage.found.map { PhoneStorage.size($0.kept) } ?? "…")
        } header: { FormHead("Always kept") } footer: { FormFoot {
            Text(PhoneStorage.never(changes: changes, files: files)).accessibilityIdentifier("storage-never")
        } }
    }
}

/// One thing saved: its name, its size and what removing it does.
private struct StorageRow: View {
    let name: String
    let bytes: Int64
    let detail: String?
    let canGo: Bool
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).foregroundStyle(Theme.text)
                Spacer(minLength: Tokens.s4)
                Text(PhoneStorage.size(bytes)).monospacedDigit().foregroundStyle(Theme.textDim)
            }
            if let detail { Text(detail).font(Words.note).foregroundStyle(Theme.textDim) }
        }
        .accessibilityElement(children: .combine)
        .swipeActions { if canGo { Button("Remove", role: .destructive, action: remove) } }
        .accessibilityActions { if canGo { Button("Remove", action: remove) } }
    }
}
