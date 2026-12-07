package com.riento.bije.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.BijouCardDto
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.bijoux.BijouBanner
import com.riento.bije.ui.bijoux.BijouResponseButton
import com.riento.bije.ui.bijoux.BijouTag
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import java.time.Instant

/** The card's width: a bubble with a card is as wide as it. */
internal val bijouCardWidth = 300.dp

/** What a Bijou card does; the conversation wires it to the session. */
class BijouCardActions(
    val open: (String) -> Unit = {},
    /** My answer from the card (no Agenda Bije offer follows, #253). */
    val respond: suspend (BijouCardDto, String) -> Unit = { _, _ -> },
    /** The answers offered (« Non » left out for the owner); `mine`: I posted the card. */
    val choices: (BijouCardDto, Boolean) -> List<String> = { _, _ -> listOf(BijouStatus.GOING, BijouStatus.MAYBE, BijouStatus.DECLINED) },
    val declineNeedsConfirmation: (BijouCardDto) -> Boolean = { false },
    val user: (String) -> UserRecord? = { null },
    /** A reduced card touched: « Demande à un organisateur de t'inviter ». */
    val hiddenTap: () -> Unit = {},
    val error: (Throwable) -> Unit = {},
    val now: () -> Instant = Instant::now,
)

/**
 * A Bijou in a conversation (layout B of the mockups, iPhone `BijouCard`): the banner with the date leaf astride it,
 * the header (« 💎 Tony a créé un Bijou »), the name, « Samedi, 21 h · Le Perchoir », the faces of who goes, then
 * « Participer » (none when cancelled or over: « Annulé » when cancelled). The whole card opens the Bijou. A reduced card (`visible = false`): banner,
 * name, date and « 🔒 Sur invitation », a tap says how to get in.
 */
@Composable
fun BijouCard(card: BijouCardDto, authorName: String, mine: Boolean, actions: BijouCardActions, modifier: Modifier = Modifier) {
    val palette = Bije.palette
    val now = actions.now()
    Column(
        modifier.widthIn(max = bijouCardWidth).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(palette.cardOnIncoming)
            .border(1.dp, palette.placeholder, RoundedCornerShape(14.dp))
            .clickable(onClick = if (card.visible) ({ actions.open(card.id) }) else actions.hiddenTap).testTag("bijouCard-${card.id}"),
    ) {
        BijouBanner(card.banner, card.startsAt, 120.dp, showsPill = true, seed = card.id, thumbnail = false)
        Column(Modifier.padding(horizontal = Spacing.m).padding(top = Spacing.xs, bottom = Spacing.m), verticalArrangement = Arrangement.spacedBy(Spacing.xxs)) {
            Text(
                BijouRules.cardHeader(card.header, authorName, mine), style = MaterialTheme.typography.labelMedium,
                color = palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            Text(card.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurface)
            val line = listOfNotNull(BijouRules.whenLine(card.startsAt, now), card.location?.takeIf { card.visible && it.isNotBlank() }).joinToString(" · ")
            Text(line, style = MaterialTheme.typography.bodyMedium, color = palette.secondaryText, maxLines = 2, overflow = TextOverflow.Ellipsis)
            // Over or cancelled: no answer any more.
            val closed = card.cancelled || BijouRules.isPast(card.startsAt, card.endsAt, now)
            when {
                !card.visible -> Text(
                    BijouRules.HIDDEN_CARD, Modifier.padding(top = Spacing.xs).testTag("bijouCard.hidden"),
                    style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = palette.secondaryText,
                )
                else -> {
                    if (card.cancelled) BijouTag("Annulé", BijouRules.TagTone.Neutral, Modifier.padding(top = Spacing.xs), struck = true)
                    else Faces(card, actions)
                    if (!closed) {
                        BijouResponseButton(
                            card.status, actions.choices(card, mine), compact = true, onRespond = { actions.respond(card, it) }, onError = actions.error,
                            modifier = Modifier.padding(top = Spacing.s).fillMaxWidth(), declineNeedsConfirmation = actions.declineNeedsConfirmation(card),
                        )
                    }
                }
            }
        }
    }
}

/** The first people who go, and « Justin, Gabou et 6 autres participent ». */
@Composable
private fun Faces(card: BijouCardDto, actions: BijouCardActions) {
    val going = card.counts?.going ?: 0
    if (going == 0 || card.goingPreview.isEmpty()) {
        Text(BijouRules.goingLabel(going), style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
        return
    }
    Row(Modifier.padding(top = Spacing.xxs).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
        val ids = card.goingPreview.take(3)
        Box {
            ids.forEachIndexed { index, id ->
                Box(
                    Modifier.offset(x = (index * 14).dp).size(22.dp).background(Bije.palette.cardOnIncoming, CircleShape),
                    contentAlignment = Alignment.Center,
                ) { Avatar(actions.user(id), 19.dp) }
            }
            Spacer(Modifier.width(22.dp + ((ids.size - 1) * 14).dp))
        }
        Spacer(Modifier.width(Spacing.s))
        Text(
            BijouRules.names(ids.map { actions.user(it)?.displayName ?: "Quelqu'un" }, going, BijouRules.NamesVerb.Participate),
            style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis,
        )
    }
}
