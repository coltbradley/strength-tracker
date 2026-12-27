import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

/// Made-up files, built byte by byte.
private enum Made {
    static func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8 & 0xff)] }
    static func le32(_ v: Int) -> [UInt8] { le16(v & 0xffff) + le16(v >> 16) }

    /// A FIT file's start: `file_id` with its type after a time, as watches write it.
    static func fit(type: UInt8, big: Bool = false, developer: Bool = false, before: [UInt8] = []) -> [UInt8] {
        var body = before
        body += [developer ? 0x60 : 0x40, 0, big ? 1 : 0, 0, 0, 2, 4, 4, 0x86, 0, 1, 0] as [UInt8]
        if developer { body += [1, 9, 2, 0] as [UInt8] }
        body += [0, 1, 2, 3, 4, type] as [UInt8]
        if developer { body += [7, 7] as [UInt8] }
        var out: [UInt8] = [14, 0x20, 0, 0]
        out += le32(body.count)
        out += Array(".FIT".utf8)
        out += [0, 0] as [UInt8]
        out += body
        out += [0, 0] as [UInt8]
        return out
    }

    static func gpx() -> [UInt8] { Array(#"<?xml version="1.0"?><gpx version="1.1"><trk/></gpx>"#.utf8) }

    /// Entries as they are, or already deflated (`method` 8).
    static func zip(_ files: [(name: String, bytes: [UInt8])], method: Int = 0, size: Int? = nil, flags: Int = 0) -> [UInt8] {
        func shorts(_ v: [Int]) -> [UInt8] { v.flatMap(le16) }
        var out: [UInt8] = [], list: [UInt8] = []
        for f in files {
            let name = Array(f.name.utf8), at = out.count
            let sizes: [UInt8] = [0, f.bytes.count, size ?? f.bytes.count].flatMap(le32)
            out += [0x50, 0x4b, 3, 4] as [UInt8]
            out += shorts([20, flags, method, 0, 0])
            out += sizes
            out += shorts([name.count, 0])
            out += name
            out += f.bytes
            list += [0x50, 0x4b, 1, 2] as [UInt8]
            list += shorts([20, 20, flags, method, 0, 0])
            list += sizes
            list += shorts([name.count, 0, 0, 0, 0, 0, 0])
            list += le32(at)
            list += name
        }
        let start = out.count
        out += list
        out += [0x50, 0x4b, 5, 6] as [UInt8]
        out += shorts([0, 0, files.count, files.count])
        out += le32(list.count)
        out += le32(start)
        out += le16(0)
        return out
    }

    static func read(_ bytes: [UInt8], _ name: String = "x") -> IncomingFile {
        IncomingFile(name: name, size: bytes.count, read: Zip.reading(Data(bytes)))
    }
}

@Suite("An incoming file, told apart")
struct IncomingFileTests {
    @Test("a FIT file by its file_id")
    func fit() {
        #expect(Made.read(Made.fit(type: 4)) == .activity(.fit))
        #expect(Made.read(Made.fit(type: 5)) == .plannedWorkout)
        #expect(Made.read(Made.fit(type: 5, big: true)) == .plannedWorkout)
        #expect(Made.read(Made.fit(type: 5, developer: true)) == .plannedWorkout)
        #expect(Made.read(Made.fit(type: 6)) == .refused(.route))
        #expect(Made.read(Made.fit(type: 2)) == .refused(.notAnActivity))
        // Another message first (its own shape, then its three bytes).
        let other: [UInt8] = [0x41, 0, 0, 49, 0, 1, 0, 3, 13, 1, 9, 9, 9]
        #expect(Made.read(Made.fit(type: 5, before: other)) == .plannedWorkout)
        // One that does not say is the server's to read.
        #expect(Made.read(Made.fit(type: 0xff)) == .activity(.fit))
        #expect(Made.read(Array(Made.fit(type: 5).prefix(20))) == .activity(.fit))
    }

    @Test("the server's own test run is an activity")
    func realShape() throws {
        let file = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../supabase/functions/endurance-sync/fixtures/synthetic-trail-run.fit").standardizedFileURL
        #expect(IncomingFile(file: file) == .activity(.fit))
        #expect(IncomingFile(file: file.appendingPathExtension("gone")) == .refused(.notOpened))
        // The same run as Export Original gives it.
        let run = [UInt8](try Data(contentsOf: file))
        #expect(Made.read(Made.zip([("22334455_ACTIVITY.fit", run)])) == .activity(.zip))
    }

    @Test("GPX and TCX by what they say, or by name")
    func xml() {
        #expect(Made.read(Made.gpx(), "a.xml") == .activity(.gpx))
        #expect(Made.read(Array("<TrainingCenterDatabase>".utf8)) == .activity(.tcx))
        #expect(Made.read(Array("odd".utf8), "Run.TCX") == .activity(.tcx))
        #expect(Made.read(Array("%PDF-1.7".utf8), "plan.pdf") == .refused(.notAnActivity))
        #expect(Made.read([]) == .refused(.empty))
        #expect(IncomingFile(name: "x", size: IncomingFile.maxBytes + 1) { _, _ in Data() } == .refused(.tooBig))
    }

    @Test("a ZIP by everything in it")
    func zips() {
        let run = ("a.fit", Made.fit(type: 4)), plan = ("b.fit", Made.fit(type: 5)), route = ("c.fit", Made.fit(type: 6))
        let note = ("readme.txt", Array("hello".utf8)), folder = ("runs/", [UInt8]())
        #expect(Made.read(Made.zip([folder, run, note, ("d.gpx", Made.gpx())])) == .activity(.zip))
        #expect(Made.read(Made.zip([plan, note])) == .plannedWorkout)
        #expect(Made.read(Made.zip([plan, run])) == .refused(.mixed))
        #expect(Made.read(Made.zip([route, run])) == .refused(.mixed))
        #expect(Made.read(Made.zip([route])) == .refused(.route))
        #expect(Made.read(Made.zip([note])) == .refused(.notAnActivity))
        // The Mac's notes beside a file are not that file.
        #expect(Made.read(Made.zip([plan, ("__MACOSX/._run.gpx", [0, 5, 22, 7])])) == .plannedWorkout)
        // One ZIP inside another is looked into.
        #expect(Made.read(Made.zip([("week.zip", Made.zip([plan]))])) == .plannedWorkout)
        #expect(Made.read(Made.zip([("week.zip", Made.zip([plan])), run])) == .refused(.mixed))
    }

    @Test("a deflated entry, from its start alone")
    func deflated() throws {
        // `trail trail trail trail`, raw: only the first bytes are asked for.
        let raw: [UInt8] = [0x2b, 0x29, 0x4a, 0xcc, 0xcc, 0x51, 0x28, 0x41, 0x27, 0x01]
        #expect(String(decoding: try Inflate.raw(Data(raw), limit: .max), as: UTF8.self) == "trail trail trail trail")
        #expect(try Inflate.raw(Data(raw), limit: 3) == Array("tra".utf8))
        // A GPX with a name that does not say so.
        let gpx: [UInt8] = [0xb3, 0x49, 0x2f, 0xa8, 0x50, 0x28, 0x4b, 0x2d, 0x2a, 0xce, 0xcc, 0xcf, 0xb3, 0x55, 0x32, 0xd4, 0x33, 0x54, 0xb2, 0xb3, 0x29, 0x29, 0xca, 0xd6, 0xb7, 0xb3, 0xd1, 0x07, 0xca, 0xd8, 0x01, 0x00]
        #expect(Made.read(Made.zip([("a.xml", gpx)], method: 8, size: 31)) == .activity(.zip))
        // A FIT workout in one stored block.
        let plan = Made.fit(type: 5)
        var block: [UInt8] = [1]
        block += Made.le16(plan.count)
        block += Made.le16(plan.count ^ 0xffff)
        block += plan
        #expect(Made.read(Made.zip([("w.fit", block)], method: 8, size: plan.count)) == .plannedWorkout)
    }

    @Test("a ZIP that cannot be read says why")
    func broken() {
        let good = Made.zip([("a.fit", Made.fit(type: 4))])
        #expect(Made.read(Array(good.dropLast(30))) == .refused(.damaged))
        #expect(Made.read(Array(good.prefix(60))) == .refused(.damaged))
        #expect(Made.read(Made.zip([("a.fit", Made.fit(type: 4))], flags: 1)) == .refused(.locked))
        #expect(Made.read(Made.zip([("a.fit", [7, 7, 7])], method: 8)) == .refused(.damaged))
        #expect(Made.read(Made.zip([("a.fit", Made.fit(type: 4))], method: 12)) == .refused(.damaged))
        #expect(Made.read(Made.zip([("a.fit", Made.fit(type: 4))], size: 17 << 20)) == .refused(.tooBig))
        #expect(Made.read(Made.zip((0..<501).map { ("\($0).txt", []) })) == .refused(.tooManyFiles))
        // Every cut and every changed byte is an answer, never a crash.
        for i in good.indices {
            _ = Made.read(Array(good.prefix(i)))
            var bent = good
            bent[i] ^= 0xff
            _ = Made.read(bent)
        }
    }
}

@Suite("What is said about an activity file")
struct ActivityFileTextTests {
    private func item(_ state: ActivityUpload.State) -> ActivityUpload {
        ActivityUpload(id: "1", owner: "o", name: "run.fit", format: "fit", addedAt: Date(timeIntervalSince1970: 0), state: state)
    }

    @Test("one line for one file, a count for many, and the activity to open")
    func rows() {
        let added = ActivityFileRow(item(.done([.init(name: "run.fit", kind: .added, activityId: "a")])))
        #expect(added.lines == ["Added."] && added.opens == "a" && !added.isProblem && !added.canTryAgain)
        let joined = ActivityFileRow(item(.done([.init(name: "run.fit", kind: .joinedGarmin, activityId: "a")])))
        #expect(joined.lines == ["Added, and joined to the copy from Garmin. It counts once."])
        let many = ActivityFileRow(item(.done([.init(name: "1", kind: .added, activityId: "a"), .init(name: "2", kind: .added, activityId: "b"),
                                               .init(name: "3", kind: .rejected("FIT has no session and no records: not an activity file"))])))
        #expect(many.lines == ["2 of 3: Added.", "1 of 3: There is no finished run or ski day in this file."])
        #expect(many.opens == nil && !many.isProblem)
        let offline = ActivityFileRow(item(.waiting(.offline)))
        #expect(offline.canTryAgain && !offline.isProblem)
        #expect(ActivityFileRow(item(.tooBig)).isProblem)
    }

    @Test("the server's reasons in plain words")
    func reasons() {
        let said = ActivityFileText.rejection
        #expect(said("FIT file failed its integrity check (CRC or size)") == ActivityFileText.refusal(.damaged))
        #expect(said("FIT holds 3 sessions (multi-sport); upload each leg separately").contains("more than one activity"))
        #expect(said("GPX holds 2 tracks; upload each separately").contains("more than one activity"))
        #expect(said("GPX has no timed points") == ActivityFileText.refusal(.notAnActivity))
        #expect(said("Could not read the ZIP: a.fit: larger than 16777216 bytes") == ActivityFileText.refusal(.tooBig))
        #expect(said("More than 200 activity files; split the archive.") == ActivityFileText.refusal(.tooManyFiles))
        #expect(said("") == ActivityFileText.refusal(.damaged))
    }

    @Test("the line on Endurance, and at sign-out")
    func summary() {
        let done = item(.done([.init(name: "r", kind: .added, activityId: "a")]))
        #expect(ActivityFileText.summary([], sending: false) == nil)
        #expect(ActivityFileText.summary([item(.waiting(.offline)), done], sending: false) == "Waiting to send 1 file")
        #expect(ActivityFileText.summary([item(.waiting(.toSend))], sending: true) == "Sending 1 file")
        #expect(ActivityFileText.summary([done, item(.tooBig)], sending: false) == "1 file could not be added")
        #expect(ActivityFileText.summary([done], sending: false) == "1 file sent")
        #expect(ActivityFileText.signOut([done]) == "")
        #expect(ActivityFileText.signOut([item(.waiting(.offline))]).contains("1 file with a run or ski day also stays here"))
    }
}
