import Foundation
import Testing
@testable import SyncedStore

@Suite struct AccountTests {
    let folder = Folder()

    @Test func eachAccountHasItsOwnFileAndSeesOnlyItsRows() async throws {
        let a = try folder.open(alice), b = try folder.open(bob)
        try await a.take(page([change("sets", "s", #"{"user_id": "\#(alice)"}"#)], cursor: #"{"w":"5"}"#, done: true))
        #expect(try b.keys("sets") == [] && b.row("sets", "s") == nil && b.position(of: training).isStart)
        try await b.take(page([change("sets", "s", nil)], cursor: #"{"w":"6"}"#, done: true))
        #expect(try a.keys("sets") == ["s"] && a.position(of: training).cursor == #"{"w":"5"}"#)
        #expect(folder.files.filter { $0.hasSuffix(".sqlite") } == ["synced-\(alice).sqlite", "synced-\(bob).sqlite"])
    }

    @Test func aFileUnderAnotherAccountsNameDoesNotOpen() async throws {
        let a = try folder.open(alice)
        try await a.take(page([change("sets", "s", "{}")], cursor: #"{"w":"5"}"#, done: true))
        try a.close()
        try FileManager.default.moveItem(at: folder.url.appendingPathComponent("synced-\(alice).sqlite"),
                                         to: folder.url.appendingPathComponent("synced-\(bob).sqlite"))
        #expect(throws: LocalStoreError.otherAccount) { try folder.open(bob) }
    }

    @Test(arguments: ["", "me", "../\(bob)", "\(alice)/../\(bob)", "\(alice).sqlite", "00000000"])
    func onlyAnAccountIdNamesAFile(_ owner: String) {
        #expect(throws: LocalStoreError.notAnAccount) { try folder.open(owner) }
        #expect(throws: LocalStoreError.notAnAccount) { try LocalStore.erase(directory: folder.url, owner: owner) }
        #expect(folder.files == [])
    }

    @Test func theCaseOfTheIdIsNotAnotherAccount() async throws {
        let store = try folder.open(alice.uppercased())
        #expect(store.owner == alice)
        try await store.take(page([change("sets", "s", #"{"user_id": "\#(alice)"}"#)], cursor: #"{"w":"5"}"#, done: true))
        try store.close()
        #expect(try folder.open(alice).keys("sets") == ["s"])
    }

    /// The whole page is refused, its own good rows and its cursor with it.
    @Test func anotherAccountsRowIsNeverStored() async throws {
        let store = try folder.open(alice)
        let before = try store.position(of: training)
        await #expect(throws: LocalStoreError.foreignRow(table: "sets")) {
            try await store.take(page([
                change("sets", "mine", #"{"user_id": "\#(alice)"}"#), change("sets", "theirs", #"{"user_id": "\#(bob)"}"#),
            ], cursor: #"{"w":"5"}"#, done: true))
        }
        #expect(try store.keys("sets") == [] && store.position(of: training) == before)
    }

    @Test func signingOutDeletesThatAccountsFileOnly() async throws {
        let a = try folder.open(alice), b = try folder.open(bob)
        try await a.take(page([change("sets", "s", "{}")], cursor: #"{"w":"5"}"#, done: true))
        let late = try a.position(of: training)
        try a.erase()
        #expect(folder.files.allSatisfy { $0.contains(bob) })
        // A pull still in flight for the first account saves nothing and
        // brings no file back.
        await #expect(throws: (any Error).self) {
            try await a.apply(page([change("sets", "t", "{}")], cursor: #"{"w":"6"}"#, done: true), to: training, from: late)
        }
        #expect(throws: (any Error).self) { try a.keys("sets") }
        #expect(folder.files.allSatisfy { $0.contains(bob) })
        #expect(try b.keys("sets") == [])
        #expect(try folder.open(alice).keys("sets") == [], "and signing in again starts from nothing")
    }

    @Test func erasingAnAccountThatIsNotOpenOrNotThere() throws {
        try folder.open(alice).close()
        try LocalStore.erase(directory: folder.url, owner: alice)
        #expect(folder.files == [])
        try LocalStore.erase(directory: folder.url, owner: alice)
    }

    @Test func theFolderIsTheUsersAlone() throws {
        _ = try folder.open()
        let mode = try FileManager.default.attributesOfItem(atPath: folder.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }
}
