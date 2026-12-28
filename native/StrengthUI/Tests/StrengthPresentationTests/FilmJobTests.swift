// A film goes on after the app was left, closed or used for something else,
// and never becomes somebody else's or another film.

import Foundation
import Testing
@testable import StrengthPresentation

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func spec(owner: String = "me", hidesEnds: Bool = true, look: MapLook = .standard, dark: Bool = false, content: [String] = ["Long trail run", "24300"]) -> FilmSpec {
    FilmSpec(activity: "a-trail", owner: owner, hidesEnds: hidesEnds, look: look, isDark: dark, frames: 570, content: content)
}

@Suite("Film job")
struct FilmJobTests {
    @Test("pieces of two seconds cover every picture once")
    func pieces() {
        let job = FilmJob(spec(), now: now)
        #expect(job.pieces == 10)
        #expect((0..<10).flatMap { Array(job.frames($0)) } == Array(0..<570))
        #expect(job.frames(9).count == 30)
    }

    @Test("one after the other, then joined, then ready")
    func through() {
        var job = FilmJob(spec(), now: now)
        for i in 0..<10 {
            #expect(job.next(.init()) == .make(i))
            job.made(i)
        }
        #expect(job.next(.init()) == .join && job.progress() == 0.99)
        job.joined()
        #expect(job.next(.init()) == .nothing && job.progress() == 1 && job.end == .ready)
    }

    @Test("left in the middle of a piece, that piece alone is made again")
    func left() {
        var job = FilmJob(spec(), now: now)
        job.made(0)
        job.made(1)
        job.dropped(2)
        #expect(job.next(.init(isAway: true)) == .wait(.away))
        #expect(job.next(.init()) == .make(2))
        #expect(abs(job.progress(30) - 150.0 / 570) < 1e-9)
        #expect(FilmText.making(job.progress()) == "Making film 21%")
    }

    @Test("a film that was ready is still there after the app was closed, and made again when its file is not")
    func kept() throws {
        var job = FilmJob(spec(), now: now)
        (0..<10).forEach { job.made($0) }
        job.joined()
        #expect(try #require(FilmJob(job.manifest, files: [], hasFilm: true, owner: "me", now: now)).end == .ready)
        let lost = try #require(FilmJob(job.manifest, files: [], hasFilm: false, owner: "me", now: now))
        #expect(lost.next(.init()) == .make(0) && lost.end == nil)
    }

    @Test("all pieces made, it may be joined while the app is away")
    func joins() {
        var job = FilmJob(spec(), now: now)
        (0..<10).forEach { job.made($0) }
        #expect(job.next(.init(isAway: true, isLifting: true, isHot: true)) == .join)
    }

    @Test("joining that went wrong while away waits for the app, and is no failure")
    func joinsOnceWhileAway() {
        var job = FilmJob(spec(), now: now)
        (0..<10).forEach { job.made($0) }
        job.joinCutOff()
        #expect(job.next(.init(isAway: true)) == .wait(.away))
        #expect(job.next(.init()) == .join && job.next(.init(isLifting: true)) == .join)
        #expect(job.end == nil)
    }

    @Test("lifting and a hot phone come before the film")
    func waits() {
        let job = FilmJob(spec(), now: now)
        #expect(job.next(.init(isLifting: true)) == .wait(.lifting))
        #expect(job.next(.init(isHot: true)) == .wait(.hot))
        #expect(job.next(.init(isAway: true, isLifting: true)) == .wait(.away))
    }

    @Test("closed and opened again it goes on with the pieces that are whole")
    func relaunched() throws {
        var job = FilmJob(spec(), now: now)
        [0, 1, 3].forEach { job.made($0) }
        let kept = try JSONDecoder().decode(FilmManifest.self, from: JSONEncoder().encode(job.manifest))
        // Piece 3 was noted but its file is gone; piece 4 was being written, and 77 is not of this film.
        let again = try #require(FilmJob(kept, files: [0, 1, 4, 77], owner: "me", now: now.addingTimeInterval(3_600)))
        #expect(again.manifest.done == [0, 1] && again.next(.init()) == .make(2))
    }

    @Test("another person, another day or another version throws it away")
    func stale() {
        let left = FilmJob(spec(), now: now).manifest
        #expect(FilmJob(left, files: [], owner: "someone else", now: now) == nil)
        #expect(FilmJob(left, files: [], owner: nil, now: now) == nil)
        #expect(FilmJob(left, files: [], owner: "me", now: now.addingTimeInterval(25 * 3_600)) == nil)
        #expect(FilmJob(left, files: [], owner: "me", now: now.addingTimeInterval(-25 * 3_600)) == nil)
        var old = left
        old.hash = "0"
        #expect(FilmJob(old, files: [], owner: "me", now: now) == nil)
        #expect(FilmJob(left, files: [], owner: "me", now: now) != nil)
    }

    @Test("anything that changes the pictures is another film, hidden ends above all")
    func changes() {
        let all = [spec(), spec(owner: "you"), spec(hidesEnds: false), spec(look: .ink), spec(dark: true), spec(content: ["Long trail run", "24301"])]
        #expect(Set(all.map(\.hash)).count == all.count)
        #expect(spec().hash == spec().hash && spec().hash == FilmSpec.mark(["\(FilmSpec.version)", "a-trail", "me", "true", "standard", "false", "", "570", FilmSpec.mark(["Long trail run", "24300"])]))
    }

    @Test("what is kept on the phone holds no place and no title")
    func quiet() throws {
        let text = String(decoding: try JSONEncoder().encode(FilmJob(spec(), now: now).manifest), as: UTF8.self)
        #expect(!text.contains("Long trail run") && !text.contains("lat") && !text.contains("lon"))
        #expect(FilmText.paused == "Your film is paused. Open the app to finish it.")
    }

    @Test("it says once that it waits, only when it may")
    func tells() {
        var job = FilmJob(spec(), now: now)
        func tell(_ around: FilmJob.Surroundings, _ may: Bool) -> Bool { job.shouldTell(around, mayNotify: may) }
        #expect(!tell(.init(isAway: true), false))
        #expect(!tell(.init(isLifting: true), true))
        #expect(tell(.init(isAway: true), true))
        #expect(!tell(.init(isAway: true), true))
    }

    @Test("three failures in a row end it; one alone does not")
    func fails() {
        var job = FilmJob(spec(), now: now)
        job.failed()
        job.failed()
        #expect(job.next(.init()) == .make(0))
        job.made(0)
        job.failed()
        job.failed()
        #expect(job.end == nil)
        job.failed()
        #expect(job.end == .failed && job.next(.init()) == .nothing)
        var other = FilmJob(spec(), now: now)
        (0..<10).forEach { other.made($0) }
        #expect(other.shown() == 0.99)
        other.unjoined()
        #expect(other.next(.init()) == .join)
        // Only what cannot be read is made again, and the bar does not go back for it.
        other.unjoined(unreadable: [3])
        #expect(other.next(.init()) == .make(3) && other.shown() == 0.99)
        other.made(3)
        // Pieces made well in between do not keep it going for ever.
        other.unjoined()
        #expect(other.end == .failed)
    }

    @Test("Film ready leaves after eight seconds in sight, never under a finger or while the screen is read aloud")
    func chipLeaves() {
        func leaves(_ stay: inout FilmChipStay, _ seconds: Double, isInSight: Bool = true, isTouched: Bool = false, isReadAloud: Bool = false) -> Bool {
            (0..<Int(seconds * 4)).contains { _ in stay.passed(0.25, isInSight: isInSight, isTouched: isTouched, isReadAloud: isReadAloud) }
        }
        var stay = FilmChipStay()
        #expect(!leaves(&stay, 5))
        #expect(!leaves(&stay, 60, isInSight: false), "under a sheet nobody has seen it")
        #expect(!leaves(&stay, 60, isTouched: true))
        #expect(!leaves(&stay, 7.5), "a touch gives it the whole time again")
        #expect(leaves(&stay, 0.5))
        var read = FilmChipStay()
        #expect(!leaves(&read, 600, isReadAloud: true))
    }

    @Test("a film that was put away stays put away after a restart, and an older note still reads")
    func putAway() throws {
        var job = FilmJob(spec(), now: now)
        let before = try JSONEncoder().encode(job.manifest)
        #expect(!String(decoding: before, as: UTF8.self).contains("isPutAway"))
        #expect(try JSONDecoder().decode(FilmManifest.self, from: before).isPutAway == nil)
        job.putAway()
        #expect(try JSONDecoder().decode(FilmManifest.self, from: JSONEncoder().encode(job.manifest)).isPutAway == true)
    }
}
