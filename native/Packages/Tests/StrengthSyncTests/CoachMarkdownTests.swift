import Foundation
import Testing
@testable import StrengthSync

/// The web version's cases (pwa/src/lib/markdown.test.ts), then what native adds.
@Suite struct CoachMarkdownTests {
    typealias M = CoachMarkdown

    @Test func inlineSpansMatchTheWebVersion() {
        #expect(M.inline("drop the **last set**") == [.text("drop the "), .bold("last set")])
        #expect(M.inline("id is `Face_Pull`") == [.text("id is "), .code("Face_Pull")])
        #expect(M.inline("**heavy**") == [.bold("heavy")])
        #expect(M.inline("(*slow*), _steady_; **heavy**!") == [
            .text("("), .italic("slow"), .text("), "), .italic("steady"), .text("; "), .bold("heavy"), .text("!"),
        ])
    }

    @Test(arguments: ["3*5 at 100", "Do 3*5 and 4*6", "Use goblet_squat_set after bent_over_row", "weight * reps",
                      "* spaced * and __ spaced __", "**", "*", "`", "[", "**open"])
    func markersThatAreNotEmphasisStayLiteral(_ s: String) {
        #expect(M.inline(s) == [.text(s)])
    }

    @Test func blocksMatchTheWebVersion() {
        #expect(M.parse("one\nstill one\n\ntwo") == [.paragraph([.text("one still one")]), .paragraph([.text("two")])])
        #expect(M.parse("- a\n- b\n- c") == [.bullets([[.text("a")], [.text("b")], [.text("c")]])])
        #expect(M.parse("1. first\n2. second") == [.numbered(start: 1, [[.text("first")], [.text("second")]])])
        #expect(M.parse("## Deload") == [.heading(level: 2, [.text("Deload")])])
        #expect(M.parse("```\n- not a bullet\n**not bold**\n```") == [.code("- not a bullet\n**not bold**")])
        #expect(M.parse("```\nabc") == [.code("abc")])
        #expect(M.parse("") == [])
        #expect(M.parse("   \n\n  ") == [])
    }

    @Test func aListInterruptedByTextKeepsCounting() {
        #expect(M.parse("1. squat\n\nrest\n\n2. press") == [
            .numbered(start: 1, [[.text("squat")]]), .paragraph([.text("rest")]), .numbered(start: 2, [[.text("press")]]),
        ])
    }

    @Test func tables() {
        #expect(M.parse("Plan:\n| Lift | Load |\n|:---|---:|\n| **Squat** | 100 kg |\n| Press |\n\nDone") == [
            .paragraph([.text("Plan:")]),
            .table(header: [[.text("Lift")], [.text("Load")]],
                   rows: [[[.bold("Squat")], [.text("100 kg")]], [[.text("Press")], []]]),
            .paragraph([.text("Done")]),
        ])
    }

    @Test func aTableNeverDropsACell() {
        #expect(M.parse("a | b\n--- | ---\n1 | 2 | 3") == [
            .table(header: [[.text("a")], [.text("b")], []], rows: [[[.text("1")], [.text("2")], [.text("3")]]]),
        ])
        #expect(M.parse("a | b\n--- | ---\n1 \\| 2 | 3") == [
            .table(header: [[.text("a")], [.text("b")]], rows: [[[.text("1 | 2")], [.text("3")]]]),
        ])
    }

    @Test func aPipeWithoutARuleIsText() {
        #expect(M.parse("100 | 110 | 120\nnext") == [.paragraph([.text("100 | 110 | 120 next")])])
    }

    @Test func aLinkCarriesTheHostItOpens() {
        #expect(M.inline("see [your bank](https://Evil.example/login) now") == [
            .text("see "),
            .link(label: "your bank", url: URL(string: "https://Evil.example/login")!, host: "evil.example"),
            .text(" now"),
        ])
    }

    @Test(arguments: [
        "[tap](javascript:alert(1))", "[tap](javascript:alert)", "[tap](data:text/html,x)", "[tap](tel:123)",
        "[tap](strength://delete)", "[tap](//evil.example)", "[tap](/local)", "[tap](https://)",
        "[tap](https://bank.com@evil.example)", "[tap](file:///etc/passwd)", "[]()", "[tap](https://a.example",
    ])
    func anythingButAPlainWebLinkStaysText(_ s: String) {
        #expect(M.inline(s) == [.text(s)])
    }

    @Test func htmlIsText() {
        for s in ["<script>alert(1)</script>", "<img src=x onerror=alert(1)>", "<a href=\"https://evil.example\">x</a>"] {
            #expect(M.parse(s) == [.paragraph([.text(s)])])
        }
    }
}
