import Testing
@testable import StrengthSync

@Suite struct CoachStreamTests {
    @Test func parsesEventsAcrossChunkBoundaries() {
        var p = CoachStreamParser()
        var events = p.feed("event: thinking\ndata: {}\n\nevent: text\ndata: {\"text\":\"Hel")
        events += p.feed("lo\"}\n\nevent: tool\ndata: {\"name\":\"get_program\"}\n\n")
        events += p.feed("event: tool_result\ndata: {\"name\":\"get_program\",\"is_error\":false}\n\nevent: done\ndata: {}\n\n")
        #expect(events == [.thinking, .text("Hello"), .tool("get_program"), .toolResult(name: "get_program", isError: false), .done])
        #expect(p.sawTerminal)
    }

    @Test func nothingAfterTheFirstTerminalEvent() {
        var p = CoachStreamParser()
        let e = p.feed("event: error\ndata: {\"message\":\"Over the daily limit\"}\n\nevent: text\ndata: {\"text\":\"late\"}\n\n")
        #expect(e == [.error("Over the daily limit")])
    }

    @Test func badJsonAndUnknownEventsAreIgnoredAndAStreamWithoutDoneIsInterrupted() {
        var p = CoachStreamParser()
        let e = p.feed("event: text\ndata: {not json}\n\nevent: mystery\ndata: {}\n\n") + p.finish()
        #expect(e.isEmpty)
        #expect(!p.sawTerminal)
    }

    @Test func aMissingIsErrorFlagReadsAsAnError() {
        var p = CoachStreamParser()
        #expect(p.feed("event: tool_result\ndata: {\"name\":\"x\"}\n\n") == [.toolResult(name: "x", isError: true)])
    }
}
