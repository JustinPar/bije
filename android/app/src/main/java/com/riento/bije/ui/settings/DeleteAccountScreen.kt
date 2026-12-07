package com.riento.bije.ui.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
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
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * « Supprimer mon compte » (#86): what goes, the password, then the deletion. On success the
 * session ends and the app is back on the onboarding screen; a wrong password stays here.
 */
@Composable
fun DeleteAccountScreen(onBack: () -> Unit, onDelete: suspend (password: String) -> Unit, onError: (Throwable) -> Unit) {
    val scope = rememberCoroutineScope()
    val palette = Bije.palette
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    // « Mot de passe incorrect. » is shown here; other errors go to onError.
    var passwordError by remember { mutableStateOf<String?>(null) }

    fun delete() {
        busy = true
        passwordError = null
        scope.launch {
            try {
                onDelete(password)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e is ApiError.Http && e.code == "invalid_credentials") passwordError = UserFacingError.deleteAccountMessage(e)
                else onError(e)
            } finally {
                busy = false
            }
        }
    }

    Scaffold(topBar = { BackBar("Supprimer mon compte", onBack) }) { padding ->
        Column(
            Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(Spacing.l).testTag("deleteAccount"),
            verticalArrangement = Arrangement.spacedBy(Spacing.m),
        ) {
            Text(
                "Ton compte sera supprimé définitivement : ton nom, ta photo et tes appareils. " +
                    "Tu quittes tous tes groupes. Les messages déjà envoyés restent visibles des autres, sous « Compte supprimé ».",
            )
            OutlinedTextField(
                password, { password = it; passwordError = null }, Modifier.fillMaxWidth().testTag("deleteAccount.password"),
                label = { Text("Mot de passe") }, singleLine = true, enabled = !busy,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
            )
            passwordError?.let {
                Row(
                    Modifier.fillMaxWidth().testTag("deleteAccount.error").semantics(mergeDescendants = true) {},
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
                ) {
                    Icon(Icons.Filled.Warning, contentDescription = null, tint = palette.failure)
                    Text(it)
                }
            }
            Button(
                ::delete, Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).testTag("deleteAccount.confirm"),
                enabled = password.isNotEmpty() && !busy,
                colors = ButtonDefaults.buttonColors(containerColor = palette.failure, contentColor = palette.onBrand),
            ) {
                if (busy) CircularProgressIndicator(Modifier.size(18.dp).padding(end = Spacing.xs), color = palette.onBrand, strokeWidth = 2.dp)
                Text("Supprimer définitivement", fontWeight = FontWeight.SemiBold)
            }
            TextButton(onBack, Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).testTag("deleteAccount.cancel"), enabled = !busy) {
                Text("Annuler", color = palette.accent)
            }
        }
    }
}
