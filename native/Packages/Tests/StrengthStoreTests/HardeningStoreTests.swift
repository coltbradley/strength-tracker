import Foundation
import Testing
@testable import StrengthStore

// ST-160: the parts of A-9 and A-16 that live in StrengthStore.

private func freshDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("st160-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func excludedFromBackup(_ url: URL) throws -> Bool {
    try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
}

@Suite struct BackupExclusionTests {
    // A-16: spec section 10, no health data in iCloud.
    @Test func theLogsDirectoryIsExcludedFromBackup() throws {
        let dir = try freshDirectory().appendingPathComponent("Strength", isDirectory: true)
        _ = try MutationLog(directory: dir, ownerId: "owner-a")
        #expect(try excludedFromBackup(dir))
    }

    @Test func theReadCachesDirectoryIsExcludedFromBackup() throws {
        let dir = try freshDirectory().appendingPathComponent("Strength", isDirectory: true)
        _ = try ReadCache(directory: dir, ownerId: "owner-a")
        #expect(try excludedFromBackup(dir))
    }
}

@Suite struct ExportFileTests {
    // A-9: written only on Export, removed after sharing, leftovers swept.
    @Test func anExportIsTheLogInAFolderOfItsOwnAndGoesAwayAfterwards() throws {
        let tmp = try freshDirectory()
        let log = try MutationLog.inMemory(ownerId: "owner-a")
        try SessionWrites.startSession(log, SessionInsert(id: "s1", plannedWorkoutId: nil, startedAt: "2026-12-08T09:00:00.000Z"))
        let url = try MutationLogExport.write(log, in: tmp)
        #expect(try Data(contentsOf: url) == log.exportJSON())
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == tmp.standardizedFileURL)
        try MutationLogExport.remove(url)
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    @Test func theSweepRemovesLeftoverExportsAndTheLegacyFileOnly() throws {
        let tmp = try freshDirectory()
        let log = try MutationLog.inMemory(ownerId: "owner-a")
        _ = try MutationLogExport.write(log, in: tmp)
        _ = try MutationLogExport.write(log, in: tmp)
        try Data("{}".utf8).write(to: tmp.appendingPathComponent("strength-changes.json"))
        try Data("keep".utf8).write(to: tmp.appendingPathComponent("unrelated.txt"))
        #expect(try MutationLogExport.sweep(tmp) == 3)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.path) == ["unrelated.txt"])
    }
}
