package com.riento.bije.ui.onboarding

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import com.riento.bije.kit.session.InviteLink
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
    /** The address of the last login, offered again; null on a fresh install (no built-in server, #5). */
    val serverUrl: String?
    suspend fun register(serverUrl: String?, invite: String, displayName: String, password: String)
    suspend fun login(serverUrl: String?, displayName: String, password: String)
}

/**
 * Invite link (or code) + name + password; « J'ai déjà un compte » switches to login. The app has no built-in
 * server (#5): « Adresse du serveur » is always shown and is the server the name and password go to; pasting a full
 * invite link fills it with the link's server, and the user can still correct it. Same texts as the iPhone's
 * `OnboardingView`.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun OnboardingScreen(actions: OnboardingActions, initialInvite: String? = null) {
    var register by rememberSaveable { mutableStateOf(true) }
    var invite by rememberSaveable { mutableStateOf(initialInvite ?: "") }
    var name by rememberSaveable { mutableStateOf("") }
    var password by rememberSaveable { mutableStateOf("") }
    var server by rememberSaveable {
        mutableStateOf(initialInvite?.let { InviteLink.parse(it)?.server } ?: actions.serverUrl ?: "")
    }
    // The opened invite link already applied: a recreated screen keeps the user's corrections.
    var appliedInvite by rememberSaveable { mutableStateOf(initialInvite) }
    // « J'accepte les conditions d'utilisation » (#3): the sign-up waits for it.
    var acceptedTerms by rememberSaveable { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    // A full link fills (replaces) the address field with its server; a bare code or a trapped link leaves it.
    fun changeInvite(text: String) {
        val linkServer = InviteLink.parse(text)?.server
        if (linkServer != null && linkServer != InviteLink.parse(invite)?.server) server = linkServer
        invite = text
    }
    // An invite link opened while the app already runs arrives as a new value.
    androidx.compose.runtime.LaunchedEffect(initialInvite) {
        if (initialInvite == null || initialInvite == appliedInvite) return@LaunchedEffect
        appliedInvite = initialInvite
        InviteLink.parse(initialInvite)?.server?.let { server = it }
        invite = initialInvite
        register = true
    }
    val clipboard = LocalClipboardManager.current
    val uriHandler = LocalUriHandler.current
    val palette = Bije.palette

    fun submit() {
        error = OnboardingValidation.displayNameError(name) ?: OnboardingValidation.passwordError(password)
            ?: if (!register && server.isBlank()) UserFacingError.message(OnboardingError.MissingServerUrl) else null
        if (error != null) return
        busy = true
        scope.launch {
            try {
                val url = server.trim().ifEmpty { null }
                if (register) actions.register(url, invite, name, password) else actions.login(url, name, password)
            } catch (e: Exception) {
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
                        invite, ::changeInvite, Modifier.weight(1f).testTag("onboarding.invite"),
                        label = { Text("Lien ou code d'invitation") }, singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Next),
                    )
                    IconButton({ clipboard.getText()?.text?.let(::changeInvite) }) {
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
            // Always shown: the server the name and password go to (#5).
            val linkServer = if (register) InviteLink.parse(invite)?.server else null
            val fieldServer = AppConfig.normalizedServerUrl(server)
            OutlinedTextField(
                server, { server = it }, Modifier.fillMaxWidth().testTag("onboarding.server"),
                label = { Text("Adresse du serveur") },
                // A placeholder would only show once focused, under the floating label.
                supportingText = {
                    val filledFromLink = linkServer != null && fieldServer == linkServer
                    Text(if (filledFromLink) "Remplie d'après ton lien d'invitation." else "Par exemple bije.exemple.fr", color = palette.secondaryText)
                },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
            )
            // The terms of the field's server, the one being joined; the showcase site's while it is unusable (#5).
            if (register) TermsCheckbox(acceptedTerms, { acceptedTerms = it }) { AppConfig.termsUrl(fieldServer) }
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
            // « Héberger ton serveur » on the showcase site, discreet (spec 2026-12-27-one-click-server-design.md).
            TextButton({ runCatching { uriHandler.openUri(AppConfig.HOSTING_URL) } }, Modifier.testTag("onboarding.hosting")) {
                Text(AppConfig.HOSTING_PROMPT, style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
            }
            // Before a login no server is known: the showcase site's pages (#5, #88), in the browser.
            FlowRow(horizontalArrangement = Arrangement.Center) {
                for ((text, tag, url) in listOf(
                    Triple("Confidentialité", "onboarding.privacy", AppConfig.privacyUrl(null)),
                    Triple("Assistance", "onboarding.support", AppConfig.supportUrl(null)),
                    Triple("Conditions d'utilisation", "onboarding.terms.link", AppConfig.termsUrl(null)),
                )) {
                    TextButton({ runCatching { uriHandler.openUri(url) } }, Modifier.testTag(tag)) {
                        Text(text, style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
                    }
                }
            }
        }
    }
}
