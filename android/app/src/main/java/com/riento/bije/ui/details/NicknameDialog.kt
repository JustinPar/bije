package com.riento.bije.ui.details

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch

/** The server's limits (#261), in Unicode characters. */
private const val MAX_NICKNAME = 32
private const val MAX_TITLE = 30

/**
 * « Toi dans « Famille » » (#261): my nickname and title in this group. Saves both fields at once; the server's
 * refusal (a taken nickname…) shows in the dialog, which stays open.
 */
@Composable
fun NicknameDialog(
    groupTitle: String,
    nickname: String?,
    title: String?,
    onSave: suspend (nickname: String, title: String) -> Unit,
    onDismiss: () -> Unit,
) {
    var nick by remember { mutableStateOf(nickname.orEmpty()) }
    var tag by remember { mutableStateOf(title.orEmpty()) }
    var error by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    fun String.fits(max: Int) = codePointCount(0, length) <= max

    AlertDialog(
        onDismiss,
        confirmButton = {
            TextButton({
                if ('@' in nick) {
                    error = "Pas de « @ » dans un surnom."
                    return@TextButton
                }
                saving = true
                error = null
                scope.launch {
                    suspendRunCatching { onSave(nick, tag) }
                        .onSuccess { onDismiss() }
                        .onFailure { error = UserFacingError.nicknameMessage(it) }
                    saving = false
                }
            }, Modifier.testTag("nickname.save"), enabled = !saving) { Text("Enregistrer") }
        },
        dismissButton = { TextButton(onDismiss) { Text("Annuler") } },
        title = { Text("Toi dans « $groupTitle »") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
                OutlinedTextField(
                    nick, { if (it.fits(MAX_NICKNAME)) { nick = it; error = null } }, Modifier.testTag("nickname.nickname"),
                    label = { Text("Surnom") }, singleLine = true, isError = error != null,
                )
                OutlinedTextField(
                    tag, { if (it.fits(MAX_TITLE)) tag = it }, Modifier.testTag("nickname.title"),
                    label = { Text("Titre") }, placeholder = { Text("Ex. : Maman d'Albert") }, singleLine = true,
                )
                error?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = Bije.palette.failure) }
            }
        },
    )
}
