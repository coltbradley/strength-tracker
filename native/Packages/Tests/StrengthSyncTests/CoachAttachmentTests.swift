import Foundation
import Testing
@testable import StrengthSync

@Suite struct CoachAttachmentTests {
    @Test func readsByTypeOrExtensionLikeReadAttachment() {
        let png = CoachAttachment.make(name: "plan.png", type: "image/png", bytes: Data([1, 2, 3]))
        #expect(png?.kind == .image && png?.data == "AQID")
        #expect(CoachAttachment.make(name: "week.csv", type: nil, bytes: Data("a,b".utf8))?.kind == .text)
        #expect(CoachAttachment.make(name: "notes.pdf", type: "", bytes: Data([0]))?.kind == .pdf)
        #expect(CoachAttachment.make(name: "clip.mov", type: "video/quicktime", bytes: Data([0])) == nil)
    }

    @Test func refusesWhatTheServerWouldRefuse() {
        let small = CoachAttachment(kind: .text, mediaType: "text/plain", name: "a.txt", data: "hi")
        #expect(CoachAttachment.check(Array(repeating: small, count: 8)) == nil)
        #expect(CoachAttachment.check(Array(repeating: small, count: 9))?.contains("max 8") == true)
        let big = CoachAttachment(kind: .image, mediaType: "image/jpeg", name: "big.jpg",
                                  data: String(repeating: "A", count: 12 * 1024 * 1024))
        #expect(CoachAttachment.check([big])?.contains("too large") == true)
        let seven = CoachAttachment(kind: .image, mediaType: "image/jpeg", name: "7.jpg",
                                    data: String(repeating: "A", count: 9 * 1024 * 1024)) // ~6.75 MB each
        #expect(CoachAttachment.check([seven, seven, seven, seven])?.contains("together") == true)
    }

    @Test func theWireCarriesAttachmentsOnlyWhenThereAreSome() {
        #expect(CoachTurn(role: .user, text: "hi").wire["attachments"] == nil)
        let t = CoachTurn(role: .user, text: "(see attached)",
                          attachments: [CoachAttachment(kind: .image, mediaType: "image/jpeg", name: "s.jpg", data: "AA==")])
        let a = (t.wire["attachments"] as? [[String: Any]])?.first
        #expect(a?["media_type"] as? String == "image/jpeg")
        #expect(a?["kind"] as? String == "image")
    }
}
