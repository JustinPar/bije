import XCTest
@testable import BijeKit

final class InlineMarkdownTests: XCTestCase {
    private typealias S = InlineMarkdown.Span

    func testBoldAndItalicMarkers() {
        XCTAssertEqual(InlineMarkdown.spans("**gras**"), [S("gras", bold: true)])
        XCTAssertEqual(InlineMarkdown.spans("__italique__"), [S("italique", italic: true)])
        XCTAssertEqual(InlineMarkdown.spans("un *mot* et _un autre_ !"),
                       [S("un "), S("mot", italic: true), S(" et "), S("un autre", italic: true), S(" !")])
        XCTAssertEqual(InlineMarkdown.spans("**gras _et italique_**"),
                       [S("gras ", bold: true), S("et italique", bold: true, italic: true)])
        XCTAssertEqual(InlineMarkdown.spans("(**oui**)"), [S("("), S("oui", bold: true), S(")")])
    }

    /// Review Focus 2: ordinary text keeps every character and gets no style.
    func testPlainTextNeverLosesCharacters() {
        let samples = [
            "snake_case_word", "file_name.txt", "2 * 3 * 4 = 24", "prix : 5*", "a ** b", "**pas fermé",
            "_a_b", "*x\ny*", "****", "https://exemple.fr/a_b_c?d=*e*f", "C:\\dossier\\fichier",
            "`pas fermé [lien](exemple.fr) # titre", "👍 _", "* liste\n* encore", "",
        ]
        for sample in samples {
            XCTAssertEqual(InlineMarkdown.plainText(sample), sample, sample)
            XCTAssertTrue(InlineMarkdown.spans(sample).allSatisfy { !$0.bold && !$0.italic }, sample)
        }
    }

    func testAttributedStringCarriesThePresentationIntents() {
        let text = InlineMarkdown.attributed("salut **toi** _là_")
        XCTAssertEqual(String(text.characters), "salut toi là")
        let runs = text.runs.map { (String(text[$0.range].characters), $0.inlinePresentationIntent) }
        XCTAssertEqual(runs.map(\.0), ["salut ", "toi", " ", "là"])
        XCTAssertNil(runs[0].1)
        XCTAssertEqual(runs[1].1, .stronglyEmphasized)
        XCTAssertEqual(runs[3].1, .emphasized)
    }

    func testPreviewTextDropsTheMarkers() {
        XCTAssertEqual(Queries.previewText(kind: "text", body: "**RDV** à _midi_", deleted: false), "RDV à midi")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "*la* plage", deleted: false), "📷 la plage")
        XCTAssertEqual(Queries.previewText(kind: "text", body: "snake_case", deleted: false), "snake_case")
    }

    /// Shared cases for links without `http(s)://` (`contract/cases/links.json`, read by every client).
    func testSharedLinkCases() throws {
        struct Case: Decodable {
            struct Link: Decodable, Equatable { let text: String; let url: String }
            let input: String
            let links: [Link]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/links.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            var links: [Case.Link] = []
            var previous: URL?
            for span in InlineMarkdown.spans(item.input) {
                defer { previous = span.link }
                guard let link = span.link else { continue }
                if link == previous, let last = links.popLast() {      // consecutive spans of one link
                    links.append(Case.Link(text: last.text + span.text, url: last.url))
                } else {
                    links.append(Case.Link(text: span.text, url: link.absoluteString))
                }
            }
            XCTAssertEqual(links, item.links, item.input)
        }
        XCTAssertFalse(InlineMarkdown.parse("va sur www.exemple.fr").formatted)   // a link is not formatting
    }
}
