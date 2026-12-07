package com.riento.bije.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import com.riento.bije.kit.presentation.InlineMarkdown
import com.riento.bije.kit.presentation.MarkdownDocument
import com.riento.bije.kit.presentation.Mentions
import com.riento.bije.ui.theme.Spacing

/**
 * A message body as the iPhone's `MarkdownText` draws it: blocks from `MarkdownDocument`, inline
 * styles from `InlineMarkdown`, mentions highlighted over the rendered text (accent color on a
 * received bubble, underlined on mine or on a styled bubble), links tappable.
 */
@Composable
fun MarkdownText(
    source: String,
    color: Color,
    accent: Color,
    onOutgoing: Boolean,
    mentionNames: List<String>,
    fontFamily: FontFamily? = null,
) {
    val document = remember(source) { MarkdownDocument.cached(source) }
    val underlineMentions = onOutgoing || accent == color
    val style = MaterialTheme.typography.bodyLarge.copy(color = color, fontFamily = fontFamily)
    Column(verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
        for (block in document.blocks) {
            when (block) {
                is MarkdownDocument.Block.Paragraph -> Text(annotated(block.spans, mentionNames, accent, underlineMentions), style = style)
                is MarkdownDocument.Block.Heading -> Text(
                    annotated(block.spans, mentionNames, accent, underlineMentions),
                    style = style.copy(fontWeight = FontWeight.Bold, fontSize = when (block.level) { 1 -> 1.3.em; 2 -> 1.15.em; else -> 1.05.em }),
                )
                is MarkdownDocument.Block.Quote -> Row(Modifier.height(IntrinsicSize.Min)) {
                    Box(Modifier.width(3.dp).fillMaxHeight().background(color.copy(alpha = 0.5f), RoundedCornerShape(2.dp)))
                    Text(annotated(block.spans, mentionNames, accent, underlineMentions), Modifier.padding(start = Spacing.s), style = style.copy(color = color.copy(alpha = 0.85f)))
                }
                is MarkdownDocument.Block.ListItem -> Row {
                    Text(block.marker, style = style, modifier = Modifier.padding(end = Spacing.xs))
                    Text(annotated(block.spans, mentionNames, accent, underlineMentions), style = style)
                }
                is MarkdownDocument.Block.CodeBlock -> Text(
                    block.code,
                    Modifier.background(color.copy(alpha = 0.1f), RoundedCornerShape(6.dp)).padding(Spacing.s),
                    style = style.copy(fontFamily = FontFamily.Monospace),
                )
            }
        }
    }
}

private fun annotated(spans: List<InlineMarkdown.Span>, mentionNames: List<String>, accent: Color, underline: Boolean): AnnotatedString {
    val text = buildAnnotatedString {
        for (span in spans) {
            val start = length
            append(span.text)
            val style = SpanStyle(
                fontWeight = if (span.bold) FontWeight.Bold else null,
                fontStyle = if (span.italic) FontStyle.Italic else null,
                textDecoration = when {
                    span.strikethrough -> TextDecoration.LineThrough
                    span.link != null -> TextDecoration.Underline
                    else -> null
                },
                fontFamily = if (span.code) FontFamily.Monospace else null,
            )
            addStyle(style, start, length)
            span.link?.let { addLink(LinkAnnotation.Url(it, TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline))), start, length) }
        }
    }
    if (mentionNames.isEmpty()) return text
    val codeRanges = buildList {
        var at = 0
        for (span in spans) {
            if (span.code) add(at until at + span.text.length)
            at += span.text.length
        }
    }
    return buildAnnotatedString {
        append(text)
        for (range in Mentions.ranges(text.text, mentionNames)) {
            // A mention that overlaps code is not one.
            if (codeRanges.any { it.first <= range.last && range.first <= it.last }) continue
            addStyle(
                if (underline) SpanStyle(fontWeight = FontWeight.SemiBold, textDecoration = TextDecoration.Underline)
                else SpanStyle(color = accent, fontWeight = FontWeight.SemiBold),
                range.first, range.last + 1,
            )
        }
    }
}
