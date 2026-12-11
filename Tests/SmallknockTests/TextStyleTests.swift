import Foundation
@testable import Smallknock
import Testing

struct TextStyleTests {
    private func links(_ text: String) -> [(label: String, url: String)] {
        let styled = TextStyle.links(in: text)
        return styled.runs.compactMap { run in
            run.link.map { (String(styled[run.range].characters), $0.absoluteString) }
        }
    }

    private func shown(_ text: String) -> String {
        String(TextStyle.links(in: text).characters)
    }

    @Test func bareAddressBecomesAShortLink() {
        let address = "https://teams.microsoft.com/l/message/19%3Acccba9e92@thread.tacv2/1794844374887?groupId=7879210e&tenantId=fe50e3b7"
        let text = "Megan replied (\(address)) to your question"
        #expect(shown(text) == "Megan replied (teams.microsoft.com/l/message/19:cccba9…) to your question")
        #expect(links(text).map(\.url) == [address])
    }

    @Test func markdownLinkShowsItsLabel() {
        let text = "See [the thread](https://example.com/a?b=1), then decide."
        #expect(shown(text) == "See the thread, then decide.")
        #expect(links(text).map(\.label) == ["the thread"])
        #expect(links(text).map(\.url) == ["https://example.com/a?b=1"])
    }

    @Test func markdownLinkKeepsParenthesesInsideItsAddress() {
        let text = "See [Foo](https://en.wikipedia.org/wiki/Foo_(bar)) (it is short)."
        #expect(shown(text) == "See Foo (it is short).")
        #expect(links(text).map(\.url) == ["https://en.wikipedia.org/wiki/Foo_(bar)"])
    }

    @Test func sentencePunctuationStaysOutsideTheLink() {
        #expect(links("Read https://example.com/docs.").map(\.url) == ["https://example.com/docs"])
        #expect(shown("Read https://example.com/docs.") == "Read example.com/docs.")
    }

    @Test func fileNamesAndOtherSchemesAreLeftAsSent() {
        for text in ["Edit notes.md and run setup.sh", "Open [the file](file:///etc/hosts)", "Try claude://resume?session=1",
                     "See [AskViews.swift](Sources/Smallknock/AskViews.swift)", "mail grant@example.com"]
        {
            #expect(links(text).isEmpty)
            #expect(shown(text) == text)
        }
    }

    @Test func codeSpansKeepAddressesLiteral() {
        let styled = TextStyle.codeSpans("Run `curl https://example.com/x` or open https://example.com/x", code: .body)
        #expect(String(styled.characters) == "Run curl https://example.com/x or open example.com/x")
        #expect(styled.runs.filter { $0.link != nil }.count == 1)
    }

    @Test func labelsDropWwwAndMarkWhatIsCut() throws {
        #expect(try TextStyle.linkLabel(#require(URL(string: "https://www.example.com/"))) == "example.com")
        #expect(try TextStyle.linkLabel(#require(URL(string: "https://example.com/a#part"))) == "example.com/a…")
    }
}
