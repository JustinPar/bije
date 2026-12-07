package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.Queries
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.ZoneId

class MarkdownDocumentTest {
    private fun s(
        text: String, bold: Boolean = false, italic: Boolean = false, strikethrough: Boolean = false,
        code: Boolean = false, link: String? = null,
    ) = InlineMarkdown.Span(text, bold, italic, strikethrough, code, link)

    private fun blocks(source: String) = MarkdownDocument.parse(source).blocks
    private fun paragraph(vararg spans: InlineMarkdown.Span) = MarkdownDocument.Block.Paragraph(spans.toList())
    private fun heading(level: Int, vararg spans: InlineMarkdown.Span) = MarkdownDocument.Block.Heading(level, spans.toList())
    private fun quote(vararg spans: InlineMarkdown.Span) = MarkdownDocument.Block.Quote(spans.toList())
    private fun item(marker: String, vararg spans: InlineMarkdown.Span) = MarkdownDocument.Block.ListItem(marker, spans.toList())
    private fun code(language: String?, text: String) = MarkdownDocument.Block.CodeBlock(language, text)

    // Inline

    @Test
    fun strikethrough() {
        assertEquals(listOf(s("c'est "), s("faux", strikethrough = true), s(" vrai")), InlineMarkdown.spans("c'est ~~faux~~ vrai"))
        assertEquals(listOf(s("les deux", bold = true, strikethrough = true)), InlineMarkdown.spans("**~~les deux~~**"))
    }

    @Test
    fun inlineCodeIsLiteral() {
        assertEquals(listOf(s("tape "), s("ls *.txt_", code = true), s(" puis")), InlineMarkdown.spans("tape `ls *.txt_` puis"))
        assertEquals(listOf(s("("), s("b", code = true), s(")")), InlineMarkdown.spans("(`b`)"))
        assertEquals(listOf(s("code", code = true), s(" ok")), InlineMarkdown.spans("`code` ok"))
    }

    /** Ruling: French apostrophes typed as backticks are not code (word-boundary rule). */
    @Test
    fun backticksInsideWordsStayLiteral() {
        for (sample in listOf("l`ami et l`autre", "a`b`c")) {
            val document = MarkdownDocument.parse(sample)
            assertEquals(sample, listOf(paragraph(s(sample))), document.blocks)
            assertFalse(sample, document.hasFormatting)
        }
        assertEquals(listOf(s("j`ai "), s("vu", code = true), s(" l`autre")), InlineMarkdown.spans("j`ai `vu` l`autre"))
    }

    @Test
    fun markdownLink() {
        assertEquals(
            listOf(s("voir "), s("le site", link = "https://exemple.fr/a_b"), s(" !")),
            InlineMarkdown.spans("voir [le site](https://exemple.fr/a_b) !"),
        )
        assertEquals(listOf(s("gras", bold = true, link = "http://x.fr")), InlineMarkdown.spans("[**gras**](http://x.fr)"))
    }

    @Test
    fun bareUrlIsALinkWithoutTrailingPunctuation() {
        val url = "https://exemple.fr/a_b_c?d=*e*f"
        assertEquals(listOf(s(url, link = url), s(".")), InlineMarkdown.spans("$url."))
        assertEquals(
            listOf(s("(voir "), s("https://x.fr/page", link = "https://x.fr/page"), s(")")),
            InlineMarkdown.spans("(voir https://x.fr/page)"),
        )
        val wiki = "https://fr.wikipedia.org/wiki/Paris_(France)"
        assertEquals(listOf(s(wiki, link = wiki), s(", ok")), InlineMarkdown.spans("$wiki, ok"))
    }

    @Test
    fun spansNeverCrossALineBreak() {
        for (sample in listOf("**a\r\nb**", "~~a\nb~~", "`a\nb`", "[a\nb](https://x.fr)", "*a\u2028b*")) {
            assertEquals(sample, sample, InlineMarkdown.plainText(sample))
        }
    }

    /** Review Focus 2: ordinary text keeps every character and gets no style. */
    @Test
    fun ordinaryTextStaysAsTyped() {
        val samples = listOf(
            "snake_case_word", "2 * 3 * 4", "**pas fermé", "~~pas fermé", "a ~ b ~ c", "~x~", "C:\\Users\\moi\\a_b",
            "a # b", "3 > 2", "1.5", "-5", "bisous :-*", "un ` seul", "``", "[lien](exemple.fr)",
            "[x](javascript:alert(1))", "[x](ftp://a.fr)", "[](https://x.fr)", "[a] (https://x.fr)",
            "#hashtag", "##", "#", ">pas de citation", "-pas une liste", "+33 6 12", "1.pas une liste",
            "12h30 : 2) ok", "```pas un bloc", "a ``` b", "http://", "xhttps://x.fr", "*", "- ", "> ", "# ",
            "1. ", "mot1. suite",
        )
        for (sample in samples) {
            val document = MarkdownDocument.parse(sample)
            assertEquals(sample, sample, document.plainText)
            assertFalse(sample, document.hasFormatting)
        }
    }

    @Test
    fun plainParagraphRoundTripsEveryCharacter() {
        val sample = "Salut,\r\nça va ?\n\n\nfile_name.txt et 2 * 3\n"
        assertEquals(listOf(paragraph(s(sample))), blocks(sample))
        assertEquals(sample, MarkdownDocument.parse(sample).plainText)
    }

    // Blocks

    @Test
    fun headings() {
        assertEquals(
            listOf(
                heading(1, s("Titre")),
                heading(2, s("Sous "), s("titre", italic = true)),
                heading(3, s("Petit")),
                paragraph(s("#### Pas un titre")),
            ),
            blocks("# Titre\n## Sous *titre*\n### Petit\n#### Pas un titre"),
        )
    }

    @Test
    fun consecutiveQuoteLinesFormOneBlock() {
        assertEquals(listOf(quote(s("un\n"), s("deux", bold = true)), paragraph(s("fin"))), blocks("> un\n> **deux**\nfin"))
    }

    @Test
    fun lists() {
        assertEquals(
            listOf(
                item("•", s("pain")), item("•", s("lait")), item("•", s("œufs")), item("1.", s("un")), item("2)", s("deux")),
            ),
            blocks("- pain\n* lait\n+ œufs\n1. un\n2) deux"),
        )
        // `* text` is a list item, not the start of an italic span.
        assertEquals(listOf(item("•", s("item*"))), blocks("* item*"))
    }

    @Test
    fun fencedCodeBlockIsVerbatim() {
        assertEquals(
            listOf(paragraph(s("avant")), code("swift", "let a = **b**\n  _x_"), paragraph(s("après"))),
            blocks("avant\n```swift\nlet a = **b**\n  _x_\n```\naprès"),
        )
        assertEquals(listOf(code(null, "")), blocks("```\n```"))
    }

    @Test
    fun unclosedFenceKeepsTheRestUnstyled() {
        assertEquals(
            listOf(item("•", s("gras", bold = true)), paragraph(s("```\n**pas gras**\n- pas une liste"))),
            blocks("- **gras**\n```\n**pas gras**\n- pas une liste"),
        )
        // The paragraph lines just before the fence join the unstyled rest (ruling, fix round 1).
        val source = "**gras**\n```\n**pas gras**"
        assertEquals(listOf(paragraph(s(source))), blocks(source))
    }

    @Test
    fun blankLinesAroundBlocksAreDropped() {
        assertEquals(listOf(paragraph(s("Intro :")), item("•", s("a"))), blocks("Intro :\n\n- a"))
        assertEquals(listOf(heading(1, s("T")), paragraph(s("Texte"))), blocks("# T\n\nTexte"))
        assertEquals(listOf(quote(s("cité")), paragraph(s("fin"))), blocks("> cité\n\nfin"))
        assertEquals(
            listOf(heading(1, s("Titre")), paragraph(s("Texte\n \nsuite")), heading(2, s("Deux"))),
            blocks("# Titre\r\n\r\nTexte\n \nsuite\n\n## Deux\n"),
        )
    }

    /** Ruling: a stray ``` line in ordinary text does not split the body. */
    @Test
    fun unclosedFenceAfterParagraphKeepsOneParagraph() {
        for (sample in listOf("hello\n```", "hello\r\nworld\r\n```\r\nmore")) {
            val document = MarkdownDocument.parse(sample)
            assertEquals(sample, listOf(paragraph(s(sample))), document.blocks)
            assertEquals(sample, document.plainText)
            assertFalse(sample, document.hasFormatting)
        }
    }

    @Test
    fun paragraphLinesBetweenBlocks() {
        assertEquals(
            listOf(paragraph(s("Courses :")), item("•", s("pain")), paragraph(s("merci\nbises"))),
            blocks("Courses :\n- pain\nmerci\nbises"),
        )
    }

    // Plain text, formatting flag, cache

    @Test
    fun plainTextStripsMarkers() {
        val source = "# Titre\n> cité\n- un\n2. deux\n```\ncode **brut**\n```\n[lien](https://x.fr) `x` ~~y~~"
        assertEquals("Titre\ncité\n• un\n2. deux\ncode **brut**\nlien x y", MarkdownDocument.parse(source).plainText)
    }

    @Test
    fun hasFormatting() {
        assertTrue(MarkdownDocument.parse("**a**").hasFormatting)
        assertTrue(MarkdownDocument.parse("- a").hasFormatting)
        assertTrue(MarkdownDocument.parse("`a`").hasFormatting)
        assertTrue(MarkdownDocument.parse("[a](https://x.fr)").hasFormatting)
        // A bare URL is tappable but is not something the writer formatted.
        assertFalse(MarkdownDocument.parse("voir https://x.fr").hasFormatting)
        assertFalse(MarkdownDocument.parse("Salut !").hasFormatting)
    }

    @Test
    fun cachedParseReturnsTheSameDocument() {
        assertEquals(MarkdownDocument.parse("**a**\n- b"), MarkdownDocument.cached("**a**\n- b"))
        assertEquals(MarkdownDocument.parse("**a**\n- b"), MarkdownDocument.cached("**a**\n- b"))
    }

    // Previews and VoiceOver

    @Test
    fun previewTextAndVoiceOverLabelHaveNoMarkers() {
        assertEquals(
            "Courses\n• pain\nici",
            Queries.previewText(kind = "text", body = "# Courses\n- **pain**\n> [ici](https://x.fr)", deleted = false),
        )
        val date = Instant.parse("2026-09-30T12:05:00Z")
        assertEquals(
            "Message de Léa, 14 h 05 : RDV à 12 h 13 h, plan",
            MessageText.accessibilityLabel(
                authorName = "Léa", isMine = false, date = date, kind = "text",
                body = "**RDV** à `12 h` ~~13 h~~, [plan](https://x.fr)", deleted = false, status = DeliveryStatus.SENT,
                zone = ZoneId.of("Europe/Paris"),
            ),
        )
    }
}
