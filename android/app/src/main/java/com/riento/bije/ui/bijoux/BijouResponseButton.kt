package com.riento.bije.ui.bijoux

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.session.BijouError
import com.riento.bije.ui.theme.Bije
import kotlinx.coroutines.launch

/** The answer button's corners, the detail page's and the card's buttons share them. */
internal val BUTTON_SHAPE = RoundedCornerShape(12.dp)

/**
 * « Participer » until I answer (one tap: « Je participe »; ▾ beside it, « Autres réponses »), then « ✓ Je participe ▾ »,
 * « Peut-être ▾ » or « Non ▾ »: a menu of the answers ([choices]: « Non » left out for the owner). An organizer who is not the owner confirms « Non » (the role goes with
 * it). No Agenda Bije offer follows « Je participe » (#253). Disabled
 * while the answer is sent (a double tap sends one). The detail page and the card ([compact]) share it.
 */
@Composable
fun BijouResponseButton(
    status: String?,
    choices: List<String>,
    compact: Boolean,
    onRespond: suspend (String) -> Unit,
    onError: (Throwable) -> Unit,
    modifier: Modifier = Modifier,
    declineNeedsConfirmation: Boolean = false,
) {
    val palette = Bije.palette
    val scope = rememberCoroutineScope()
    var menu by remember { mutableStateOf(false) }
    var sending by remember { mutableStateOf(false) }
    var confirmDecline by remember { mutableStateOf(false) }
    val known = BijouStatus.known(status)
    val unanswered = known == null || known == BijouStatus.INVITED
    val tone = if (known == BijouStatus.GOING) palette.goingGreen else palette.tagNeutral

    fun send(choice: String) {
        if (sending) return
        sending = true
        scope.launch {
            try {
                onRespond(choice)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (_: BijouError.Unavailable) {
                // The page closes itself with its own message.
            } catch (e: Exception) {
                onError(e)
            } finally {
                sending = false
            }
        }
    }

    val height = if (compact) 40.dp else 48.dp
    // Before any answer, « Participer » answers « Je participe » in one tap; ▾ beside it offers the other answers.
    // Once answered, the button itself opens them.
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(if (compact) 4.dp else 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) {
            Button(
                { if (unanswered) send(BijouStatus.GOING) else menu = true },
                Modifier.fillMaxWidth().height(height).testTag("bijou.response"),
                enabled = !sending, shape = BUTTON_SHAPE,
                colors = if (unanswered) ButtonDefaults.buttonColors(containerColor = palette.primary, contentColor = palette.onBrand)
                else ButtonDefaults.buttonColors(containerColor = tone.copy(alpha = TAG_TINT), contentColor = tone),
                contentPadding = PaddingValues(horizontal = if (compact) 8.dp else 12.dp, vertical = 0.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (sending) {
                        CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp, color = if (unanswered) palette.onBrand else tone)
                        Spacer(Modifier.width(6.dp))
                    }
                    Text(
                        BijouRules.responseButton(known), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        style = if (compact) MaterialTheme.typography.labelLarge else MaterialTheme.typography.titleSmall,
                    )
                }
            }
            DropdownMenu(menu, { menu = false }) {
                choices.forEach { choice ->
                    DropdownMenuItem(
                        { Text(BijouRules.choiceLabel(choice)) },
                        {
                            menu = false
                            when {
                                choice == known -> Unit
                                choice == BijouStatus.DECLINED && declineNeedsConfirmation -> confirmDecline = true
                                else -> send(choice)
                            }
                        },
                        Modifier.testTag("bijou.response.$choice"),
                        trailingIcon = if (choice == known) ({ Icon(Icons.Filled.Check, "choisi") }) else null,
                    )
                }
            }
        }
        if (unanswered) {
            Button(
                { menu = true }, Modifier.size(height).semantics { contentDescription = "Autres réponses" }
                    .testTag("bijou.response.more"),
                enabled = !sending, shape = BUTTON_SHAPE, contentPadding = PaddingValues(0.dp),
                colors = ButtonDefaults.buttonColors(containerColor = palette.primary, contentColor = palette.onBrand),
            ) { Icon(Icons.Filled.ArrowDropDown, null) }
        }
    }
    if (confirmDecline) {
        AlertDialog(
            { confirmDecline = false },
            confirmButton = {
                TextButton({ confirmDecline = false; send(BijouStatus.DECLINED) }) { Text(BijouRules.DECLINE_CONFIRM_BUTTON, color = palette.failure) }
            },
            dismissButton = { TextButton({ confirmDecline = false }) { Text("Annuler") } },
            title = { Text(BijouRules.DECLINE_CONFIRMATION) },
        )
    }
}

/** The answer button of a Bijou I hold, with the rules of its owner and organizers. */
@Composable
fun BijouResponseButton(
    bijou: BijouDto,
    me: String,
    compact: Boolean,
    onRespond: suspend (String) -> Unit,
    onError: (Throwable) -> Unit,
    modifier: Modifier = Modifier,
) = BijouResponseButton(
    bijou.status, BijouRules.responseChoices(bijou, me), compact, onRespond, onError, modifier,
    declineNeedsConfirmation = BijouRules.declineNeedsConfirmation(bijou, me),
)
