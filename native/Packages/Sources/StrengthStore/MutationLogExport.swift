// The queue sheet's Export (ST-160, audit A-9). The whole mutation log,
// acknowledged rows and check-in and injury payloads included, used to be
// written to the temp directory every time the sheet appeared or the log
// changed, with default protection, and never removed. Now it is written only
// when Export is tapped, into a folder of its own with complete file
// protection, and removed when the share sheet closes; anything a crash left
// behind is swept the next time the sheet opens.

import Foundation

public enum MutationLogExport {
    static let folderPrefix = "strength-export-"
    /// What older builds left in the temp directory on every queue change.
    static let legacyFile = "strength-changes.json"

    /// Writes the export to a fresh folder in `directory`; the caller removes
    /// it (`remove`) once it has been shared.
    public static func write(_ log: MutationLog,
                             in directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let folder = directory.appendingPathComponent(folderPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("strength-changes.json")
        #if os(iOS)
        try log.exportJSON().write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try log.exportJSON().write(to: url, options: .atomic)
        #endif
        return url
    }

    /// Removes an export written by `write`, with its folder.
    public static func remove(_ url: URL) throws {
        try FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// Removes every export folder left in `directory` and the legacy file.
    /// Returns how many items it removed.
    @discardableResult
    public static func sweep(_ directory: URL = FileManager.default.temporaryDirectory) throws -> Int {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        var removed = 0
        for name in names where name.hasPrefix(folderPrefix) || name == legacyFile {
            try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            removed += 1
        }
        return removed
    }
}
