package com.riento.bije.ui.onboarding

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.riento.bije.R
import com.riento.bije.kit.session.AppConfig
import com.riento.bije.kit.session.OnboardingError
import com.riento.bije.kit.session.OnboardingValidation
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.safety.TermsCheckbox
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch

/** What the screen asks of the session; the real one is `SessionController`, tests pass a fake. */
interface OnboardingActions {
    val serverUrl: String
    suspend fun register(serverUrl: String, invite: String, displayName: String, password: String)
    suspend fun login(serverUrl: String, displayName: String, password: String)
}

/**
 * Invite link (or code) + name + password; « J'ai déjà un compte » switches to login. The server
 * field is folded under « Serveur ». Same texts as the iPhone's `OnboardingView`.
 */
@Composable
fun OnboardingScreen(actions: OnboardingActions, initialInvite: String? = null) {
    var register by rememberSaveable { mutableStateOf(true) }
    var invite by rememberSaveable { mutableStateOf(initialInvite ?: "") }
    var name by rememberSaveable { mutableStateOf("") }
    var password by rememberSaveable { mutableStateOf("") }
    var server by rememberSaveable { mutableStateOf(actions.serverUrl) }
    var showServer by rememberSaveable { mutableStateOf(false) }
    // « J'accepte les conditions d'utilisation » (#3): the sign-up waits for it.
    var acceptedTerms by rememberSaveable { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    // An invite link opened while the app already runs arrives as a new value.
    androidx.compose.runtime.LaunchedEffect(initialInvite) {
        initialInvite?.let { invite = it; register = true }
    }
    val clipboard = LocalClipboardManager.current
    val uriHandler = LocalUriHandler.current
    val palette = Bije.palette

    fun submit() {
        error = OnboardingValidation.displayNameError(name) ?: OnboardingValidation.passwordError(password)
        if (error != null) return
        busy = true
        scope.launch {
            try {
                val url = server.trim().ifEmpty { actions.serverUrl }
                if (register) actions.register(url, invite, name, password) else actions.login(url, name, password)
            } catch (e: Exception) {
                if (e is OnboardingError.InvalidServerUrl) showServer = true
                error = if (register) UserFacingError.registrationMessage(e) else UserFacingError.message(e)
            } finally {
                busy = false
            }
        }
    }

    Surface(Modifier.fillMaxSize()) {
        Column(
            Modifier.fillMaxSize().systemBarsPadding().imePadding().verticalScroll(rememberScrollState())
                .padding(horizontal = Spacing.xl, vertical = Spacing.l),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(Spacing.m),
        ) {
            Spacer(Modifier.size(Spacing.xl))
            Image(
                painterResource(R.drawable.logo), contentDescription = "Bije",
                modifier = Modifier.widthIn(max = 220.dp).fillMaxWidth(),
            )
            Text(
                if (register) "Rejoins tes proches sur Bije." else "Content de te revoir.",
                style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold),
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.size(Spacing.s))
            if (register) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(
                        invite, { invite = it }, Modifier.weight(1f).testTag("onboarding.invite"),
                        label = { Text("Lien ou code d'invitation") }, singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Next),
                    )
                    IconButton({ clipboard.getText()?.text?.let { invite = it } }) {
                        Icon(Icons.Filled.ContentPaste, contentDescription = "Coller", tint = palette.primary)
                    }
                }
            }
            OutlinedTextField(
                name, { name = it }, Modifier.fillMaxWidth().testTag("onboarding.name"),
                label = { Text("Ton nom") }, singleLine = true,
                supportingText = if (register) ({ Text("Ton nom est aussi ton identifiant de connexion.", color = palette.secondaryText) }) else null,
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Next),
            )
            OutlinedTextField(
                password, { password = it }, Modifier.fillMaxWidth().testTag("onboarding.password"),
                label = { Text("Mot de passe (8 caractères minimum)") }, singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
            )
            TextButton({ showServer = !showServer }, Modifier.align(Alignment.Start)) {
                Text(if (showServer) "Serveur ▾" else "Serveur ▸", color = palette.accent)
            }
            AnimatedVisibility(showServer) {
                OutlinedTextField(
                    server, { server = it }, Modifier.fillMaxWidth().testTag("onboarding.server"),
                    placeholder = { Text(AppConfig.DEFAULT_SERVER_URL) }, singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
                )
            }
            if (register) TermsCheckbox(acceptedTerms, { acceptedTerms = it }) { AppConfig.termsUrl(server.trim().ifEmpty { actions.serverUrl }) }
            error?.let {
                Row(
                    Modifier.fillMaxWidth().testTag("onboarding.error").semantics(mergeDescendants = true) {},
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
                ) {
                    Icon(Icons.Filled.Warning, contentDescription = null, tint = palette.failure)
                    Text(it)
                }
            }
            Button(
                ::submit, Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).testTag("onboarding.submit"),
                enabled = !busy && (!register || acceptedTerms),
                colors = ButtonDefaults.buttonColors(containerColor = palette.primary, contentColor = palette.onBrand),
            ) {
                if (busy) CircularProgressIndicator(Modifier.size(18.dp).padding(end = Spacing.xs), color = palette.onBrand, strokeWidth = 2.dp)
                Text(if (register) "Créer mon compte" else "Se connecter", fontWeight = FontWeight.SemiBold)
            }
            TextButton(
                { register = !register; error = null },
                Modifier.heightIn(min = Sizes.minTapTarget).testTag("onboarding.switch").semantics { contentDescription = if (register) "J'ai déjà un compte" else "J'ai une invitation" },
            ) {
                Text(if (register) "J'ai déjà un compte" else "J'ai une invitation", color = palette.accent)
            }
            // The privacy page of the server being typed in (#88), in the browser.
            TextButton(
                { runCatching { uriHandler.openUri(AppConfig.privacyUrl(server.trim().ifEmpty { actions.serverUrl })) } },
                Modifier.testTag("onboarding.privacy"),
            ) {
                Text("Confidentialité", style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
            }
        }
    }
}
