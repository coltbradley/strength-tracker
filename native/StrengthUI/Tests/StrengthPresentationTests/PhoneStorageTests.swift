import Foundation
import Testing
@testable import StrengthPresentation

@Suite struct PhoneStorageTests {
    typealias Map = PhoneStorage.Map

    @Test func whatIsBusyIsListedAndNeverFreed() {
        let s = PhoneStorage(maps: [Map(id: "a", name: "Small", bytes: 10), Map(id: "b", name: "Open", bytes: 500, busy: .open), Map(id: "c", name: "Big", bytes: 100)],
                             parts: [.init(kind: .skiPictures, bytes: 7), .init(kind: .film, bytes: 40, busy: .making), .init(kind: .reads, bytes: 0)], kept: 1000)
        #expect(s.maps.map(\.id) == ["b", "c", "a"])
        #expect(s.parts.map(\.kind) == [.skiPictures, .film], "nothing saved is no row")
        #expect(s.total == 1657 && s.mapBytes == 610)
        #expect(s.canFree == 117, "neither the log nor what is in use")
        #expect(s.freeMaps.map(\.id) == ["c", "a"] && s.freeParts.map(\.kind) == [.skiPictures])
        let after = s.without(maps: ["a", "b", "c"], [.skiPictures, .film])
        #expect(after.maps.map(\.id) == ["b"] && after.parts.map(\.kind) == [.film] && after.canFree == 0 && after.total == 1540)
    }

    @Test func everyRowSaysWhatRemovingItDoesOrWhyItStays() {
        #expect(Map(id: "a", name: "A", bytes: 1, lastOpened: "2026-12-22").detail(today: "2026-12-28") == "Last opened Tue 22 Dec")
        #expect(Map(id: "a", name: "A", bytes: 1, lastOpened: "2026-12-22", busy: .open).detail(today: "2026-12-28") == "Open behind this page. Close it to remove it.")
        #expect(Map(id: "a", name: "A", bytes: 1).detail(today: "2026-12-28") == nil)
        #expect(PhoneStorage.Part(kind: .reads, bytes: 1).detail == "Downloads again when you open it.")
        #expect(PhoneStorage.Part(kind: .film, bytes: 1, busy: .making).detail == "Being made. It can go when it is done.")
    }

    @Test func theLogIsNeverRemovedAndWhatWaitsIsCounted() {
        #expect(PhoneStorage.never(changes: 0, files: 0) == "Your workouts are never removed here.")
        #expect(PhoneStorage.never(changes: 1, files: 0) == "Your workouts are never removed here. Still to send: 1 change.")
        #expect(PhoneStorage.never(changes: 3, files: 2) == "Your workouts are never removed here. Still to send: 3 changes and 2 activity files.")
    }

    @Test func aMapWithoutAPlaceSaysWhereItIs() {
        #expect(PhoneStorage.mapName("Chamonix", bbox: [6, 45, 7, 46]) == "Chamonix")
        #expect(PhoneStorage.mapName(nil, bbox: [6.8, 45.9, 6.9, 45.94]) == "Near 45.92° N, 6.85° E")
        #expect(PhoneStorage.mapName("This area", bbox: [-70.1, -33.5, -70.1, -33.5]) == "Near 33.50° S, 70.10° W")
    }

    @Test func aFolderIsAllThatIsInItButWhatIsLeftOut() throws {
        let files = FileManager.default, root = files.temporaryDirectory.appendingPathComponent("room-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let inner = root.appendingPathComponent("film", isDirectory: true)
        try files.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data(count: 1000).write(to: root.appendingPathComponent("log.sqlite"))
        try Data(count: 300).write(to: inner.appendingPathComponent("Run.mp4"))
        #expect(FileRoom.bytes(root) == 1300)
        #expect(FileRoom.bytes(root, except: [inner]) == 1000)
        #expect(FileRoom.bytes(root.appendingPathComponent("gone")) == 0)
    }
}
