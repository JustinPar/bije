package com.riento.bije.ui.settings

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.InviteDto
import com.riento.bije.kit.presentation.Invites
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * « Inviter quelqu'un » (spec 2026-12-27-one-click-server-design.md): one or ten sign-ups, valid 7 days, shared through
 * the system's share sheet; below, my invitations in progress, each copied or revoked. A server older than the
 * invitations answers 404: the screen says so instead.
 */
@Composable
fun InvitesScreen(live: LiveSession, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val palette = Bije.palette
    var choice by rememberSaveable { mutableStateOf(Invites.Choice.ONE) }
    var invites by remember { mutableStateOf<List<InviteDto>?>(null) }
    var unsupported by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        try {
            invites = live.invites()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (Invites.isUnsupported(e)) unsupported = true else failure = Invites.failure(e)
        }
    }

    fun create() {
        busy = true
        scope.launch {
            try {
                val invite = live.createInvite(choice)
                invites = listOf(invite) + (invites ?: emptyList()).filter { it.code != invite.code }
                share(context, invite.link)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (Invites.isUnsupported(e)) unsupported = true
                else Toast.makeText(context, Invites.failure(e), Toast.LENGTH_LONG).show()
            }
            busy = false
        }
    }

    fun revoke(invite: InviteDto) {
        scope.launch {
            try {
                live.revokeInvite(invite.code)
                invites = invites?.filter { it.code != invite.code }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // 404: already gone (used up, expired, revoked elsewhere): the row goes too.
                if ((e as? com.riento.bije.kit.net.ApiError.Http)?.status == 404) invites = invites?.filter { it.code != invite.code }
                else Toast.makeText(context, Invites.failure(e), Toast.LENGTH_LONG).show()
            }
        }
    }

    Scaffold(topBar = { BackBar(Invites.TITLE, onBack) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).testTag("invites")) {
            if (unsupported) {
                Text(Invites.UNSUPPORTED, Modifier.padding(Spacing.l).testTag("invites.unsupported"), color = palette.secondaryText)
                return@Column
            }
            Column(Modifier.padding(top = Spacing.s)) {
                Invites.Choice.entries.forEach { option ->
                    Row(
                        Modifier.fillMaxWidth().selectable(choice == option, role = Role.RadioButton, onClick = { choice = option })
                            .heightIn(min = Sizes.minTapTarget).padding(horizontal = Spacing.l).testTag("invites.choice.${option.name.lowercase()}"),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                    ) {
                        RadioButton(choice == option, onClick = null)
                        Text(option.label)
                    }
                }
            }
            SectionFooter(Invites.HELP)
            Button(
                ::create, Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.m).heightIn(min = Sizes.minTapTarget)
                    .testTag("invites.create"),
                enabled = !busy,
                colors = ButtonDefaults.buttonColors(containerColor = palette.primary, contentColor = palette.onBrand),
            ) {
                if (busy) CircularProgressIndicator(Modifier.size(18.dp).padding(end = Spacing.xs), color = palette.onBrand, strokeWidth = 2.dp)
                Text(Invites.CREATE, fontWeight = FontWeight.SemiBold)
            }

            SectionHeader(Invites.CURRENT)
            val list = invites
            when {
                failure != null && list == null -> Text(failure!!, Modifier.padding(horizontal = Spacing.l), color = palette.secondaryText)
                list == null -> CircularProgressIndicator(Modifier.padding(Spacing.l).align(Alignment.CenterHorizontally))
                list.isEmpty() -> Text(Invites.EMPTY, Modifier.padding(horizontal = Spacing.l).testTag("invites.empty"), color = palette.secondaryText)
                else -> list.forEach { invite ->
                    InviteRow(invite, onCopy = { copy(context, invite.link) }, onRevoke = { revoke(invite) })
                    HorizontalDivider()
                }
            }
        }
    }
}

/** One invitation: what is left and until when, « Copier » and « Retirer » (no confirmation). */
@Composable
private fun InviteRow(invite: InviteDto, onCopy: () -> Unit, onRevoke: () -> Unit) {
    val palette = Bije.palette
    Row(
        Modifier.fillMaxWidth().padding(start = Spacing.l, end = Spacing.s, top = Spacing.xs, bottom = Spacing.xs).testTag("invites.row.${invite.code}"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(Invites.row(invite), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
        TextButton(onCopy, Modifier.testTag("invites.copy.${invite.code}")) { Text(Invites.COPY, color = palette.accent) }
        TextButton(onRevoke, Modifier.testTag("invites.revoke.${invite.code}")) { Text(Invites.REVOKE, color = palette.failure) }
    }
}

/** The system's share sheet with « Rejoins-moi sur Bije : <lien> ». */
private fun share(context: Context, link: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, Invites.shareText(link))
    runCatching { context.startActivity(Intent.createChooser(send, Invites.TITLE)) }
}

private fun copy(context: Context, link: String) {
    context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText(Invites.TITLE, link))
    Toast.makeText(context, Invites.COPIED, Toast.LENGTH_SHORT).show()
}
