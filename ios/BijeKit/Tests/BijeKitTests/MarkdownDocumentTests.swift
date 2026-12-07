import XCTest
@testable import BijeKit

final class MarkdownDocumentTests: XCTestCase {
    private typealias S = InlineMarkdown.Span
    private typealias B = MarkdownDocument.Block

    private func blocks(_ source: String) -> [B] { MarkdownDocument(parsing: source).blocks }

    // MARK: Inline

    func testStrikethrough() {
        XCTAssertEqual(InlineMarkdown.spans("c'est ~~faux~~ vrai"),
                       [S("c'est "), S("faux", strikethrough: true), S(" vrai")])
        XCTAssertEqual(InlineMarkdown.spans("**~~les deux~~**"), [S("les deux", bold: true, strikethrough: true)])
    }

    func testInlineCodeIsLiteral() {
        XCTAssertEqual(InlineMarkdown.spans("tape `ls *.txt_` puis"),
                       [S("tape "), S("ls *.txt_", code: true), S(" puis")])
        XCTAssertEqual(InlineMarkdown.spans("(`b`)"), [S("("), S("b", code: true), S(")")])
        XCTAssertEqual(InlineMarkdown.spans("`code` ok"), [S("code", code: true), S(" ok")])
    }

    /// Ruling: French apostrophes typed as backticks are not code (word-boundary rule).
    func testBackticksInsideWordsStayLiteral() {
        for sample in ["l`ami et l`autre", "a`b`c"] {
            let document = MarkdownDocument(parsing: sample)
            XCTAssertEqual(document.blocks, [.paragraph([S(sample)])], sample)
            XCTAssertFalse(document.hasFormatting, sample)
        }
        XCTAssertEqual(InlineMarkdown.spans("j`ai `vu` l`autre"),
                       [S("j`ai "), S("vu", code: true), S(" l`autre")])
    }

    func testMarkdownLink() {
        let url = URL(string: "https://exemple.fr/a_b")!
        XCTAssertEqual(InlineMarkdown.spans("voir [le site](https://exemple.fr/a_b) !"),
                       [S("voir "), S("le site", link: url), S(" !")])
        XCTAssertEqual(InlineMarkdown.spans("[**gras**](http://x.fr)"),
                       [S("gras", bold: true, link: URL(string: "http://x.fr")!)])
    }

    func testBareURLIsALinkWithoutTrailingPunctuation() {
        let url = URL(string: "https://exemple.fr/a_b_c?d=*e*f")!
        XCTAssertEqual(InlineMarkdown.spans("https://exemple.fr/a_b_c?d=*e*f."),
                       [S("https://exemple.fr/a_b_c?d=*e*f", link: url), S(".")])
        XCTAssertEqual(InlineMarkdown.spans("(voir https://x.fr/page)"),
                       [S("(voir "), S("https://x.fr/page", link: URL(string: "https://x.fr/page")!), S(")")])
        let wiki = URL(string: "https://fr.wikipedia.org/wiki/Paris_(France)")!
        XCTAssertEqual(InlineMarkdown.spans("https://fr.wikipedia.org/wiki/Paris_(France), ok"),
                       [S("https://fr.wikipedia.org/wiki/Paris_(France)", link: wiki), S(", ok")])
    }

    func testSpansNeverCrossALineBreak() {
        for sample in ["**a\r\nb**", "~~a\nb~~", "`a\nb`", "[a\nb](https://x.fr)", "*a\u{2028}b*"] {
            XCTAssertEqual(InlineMarkdown.plainText(sample), sample, sample)
        }
    }

    /// Review Focus 2: ordinary text keeps every character and gets no style.
    func testOrdinaryTextStaysAsTyped() {
        let samples = [
            "snake_case_word", "2 * 3 * 4", "**pas fermé", "~~pas fermé", "a ~ b ~ c", "~x~", "C:\\Users\\moi\\a_b",
            "a # b", "3 > 2", "1.5", "-5", "bisous :-*", "un ` seul", "``", "[lien](exemple.fr)",
            "[x](javascript:alert(1))", "[x](ftp://a.fr)", "[](https://x.fr)", "[a] (https://x.fr)",
            "#hashtag", "##", "#", ">pas de citation", "-pas une liste", "+33 6 12", "1.pas une liste",
            "12h30 : 2) ok", "```pas un bloc", "a ``` b", "http://", "xhttps://x.fr", "*", "- ", "> ", "# ",
            "1. ", "mot1. suite",
        ]
        for sample in samples {
            let document = MarkdownDocument(parsing: sample)
            XCTAssertEqual(document.plainText, sample, sample)
            XCTAssertFalse(document.hasFormatting, sample)
        }
    }

    func testPlainParagraphRoundTripsEveryCharacter() {
        let sample = "Salut,\r\nça va ?\n\n\nfile_name.txt et 2 * 3\n"
        XCTAssertEqual(blocks(sample), [.paragraph([S(sample)])])
        XCTAssertEqual(MarkdownDocument(parsing: sample).plainText, sample)
    }

    // MARK: Blocks

    func testHeadings() {
        XCTAssertEqual(blocks("# Titre\n## Sous *titre*\n### Petit\n#### Pas un titre"), [
            .heading(level: 1, [S("Titre")]),
            .heading(level: 2, [S("Sous "), S("titre", italic: true)]),
            .heading(level: 3, [S("Petit")]),
            .paragraph([S("#### Pas un titre")]),
        ])
    }

    func testConsecutiveQuoteLinesFormOneBlock() {
        XCTAssertEqual(blocks("> un\n> **deux**\nfin"), [
            .quote([S("un\n"), S("deux", bold: true)]),
            .paragraph([S("fin")]),
        ])
    }

    func testLists() {
        XCTAssertEqual(blocks("- pain\n* lait\n+ œufs\n1. un\n2) deux"), [
            .listItem(marker: "•", [S("pain")]),
            .listItem(marker: "•", [S("lait")]),
            .listItem(marker: "•", [S("œufs")]),
            .listItem(marker: "1.", [S("un")]),
            .listItem(marker: "2)", [S("deux")]),
        ])
        // `* text` is a list item, not the start of an italic span.
        XCTAssertEqual(blocks("* item*"), [.listItem(marker: "•", [S("item*")])])
    }

    func testFencedCodeBlockIsVerbatim() {
        XCTAssertEqual(blocks("avant\n```swift\nlet a = **b**\n  _x_\n```\naprès"), [
            .paragraph([S("avant")]),
            .codeBlock(language: "swift", "let a = **b**\n  _x_"),
            .paragraph([S("après")]),
        ])
        XCTAssertEqual(blocks("```\n```"), [.codeBlock(language: nil, "")])
    }

    func testUnclosedFenceKeepsTheRestUnstyled() {
        XCTAssertEqual(blocks("- **gras**\n```\n**pas gras**\n- pas une liste"), [
            .listItem(marker: "•", [S("gras", bold: true)]),
            .paragraph([S("```\n**pas gras**\n- pas une liste")]),
        ])
        // The paragraph lines just before the fence join the unstyled rest (ruling, fix round 1).
        let source = "**gras**\n```\n**pas gras**"
        XCTAssertEqual(blocks(source), [.paragraph([S(source)])])
    }

    func testBlankLinesAroundBlocksAreDropped() {
        XCTAssertEqual(blocks("Intro :\n\n- a"), [.paragraph([S("Intro :")]), .listItem(marker: "•", [S("a")])])
        XCTAssertEqual(blocks("# T\n\nTexte"), [.heading(level: 1, [S("T")]), .paragraph([S("Texte")])])
        XCTAssertEqual(blocks("> cité\n\nfin"), [.quote([S("cité")]), .paragraph([S("fin")])])
        XCTAssertEqual(blocks("# Titre\r\n\r\nTexte\n \nsuite\n\n## Deux\n"), [
            .heading(level: 1, [S("Titre")]),
            .paragraph([S("Texte\n \nsuite")]),
            .heading(level: 2, [S("Deux")]),
        ])
    }

    /// Ruling: a stray ``` line in ordinary text does not split the body.
    func testUnclosedFenceAfterParagraphKeepsOneParagraph() {
        for sample in ["hello\n```", "hello\r\nworld\r\n```\r\nmore"] {
            let document = MarkdownDocument(parsing: sample)
            XCTAssertEqual(document.blocks, [.paragraph([S(sample)])], sample)
            XCTAssertEqual(document.plainText, sample)
            XCTAssertFalse(document.hasFormatting, sample)
        }
    }

    func testParagraphLinesBetweenBlocks() {
        XCTAssertEqual(blocks("Courses :\n- pain\nmerci\nbises"), [
            .paragraph([S("Courses :")]),
            .listItem(marker: "•", [S("pain")]),
            .paragraph([S("merci\nbises")]),
        ])
    }

    // MARK: Plain text, formatting flag, cache

    func testPlainTextStripsMarkers() {
        let source = "# Titre\n> cité\n- un\n2. deux\n```\ncode **brut**\n```\n[lien](https://x.fr) `x` ~~y~~"
        XCTAssertEqual(MarkdownDocument(parsing: source).plainText,
                       "Titre\ncité\n• un\n2. deux\ncode **brut**\nlien x y")
    }

    func testHasFormatting() {
        XCTAssertTrue(MarkdownDocument(parsing: "**a**").hasFormatting)
        XCTAssertTrue(MarkdownDocument(parsing: "- a").hasFormatting)
        XCTAssertTrue(MarkdownDocument(parsing: "`a`").hasFormatting)
        XCTAssertTrue(MarkdownDocument(parsing: "[a](https://x.fr)").hasFormatting)
        // A bare URL is tappable but is not something the writer formatted.
        XCTAssertFalse(MarkdownDocument(parsing: "voir https://x.fr").hasFormatting)
        XCTAssertFalse(MarkdownDocument(parsing: "Salut !").hasFormatting)
    }

    func testCachedParseReturnsTheSameDocument() {
        XCTAssertEqual(MarkdownDocument.cached("**a**\n- b"), MarkdownDocument(parsing: "**a**\n- b"))
        XCTAssertEqual(MarkdownDocument.cached("**a**\n- b"), MarkdownDocument(parsing: "**a**\n- b"))
    }

    // MARK: Previews and VoiceOver

    func testPreviewTextAndVoiceOverLabelHaveNoMarkers() {
        XCTAssertEqual(Queries.previewText(kind: "text", body: "# Courses\n- **pain**\n> [ici](https://x.fr)",
                                           deleted: false),
                       "Courses\n• pain\nici")
        var paris = Calendar(identifier: .gregorian)
        paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        let date = ISO8601DateFormatter().date(from: "2026-09-30T12:05:00Z")!
        XCTAssertEqual(MessageText.accessibilityLabel(authorName: "Léa", isMine: false, date: date, kind: "text",
                                                      body: "**RDV** à `12 h` ~~13 h~~, [plan](https://x.fr)",
                                                      deleted: false, status: .sent, calendar: paris),
                       "Message de Léa, 14 h 05 : RDV à 12 h 13 h, plan")
    }
}
