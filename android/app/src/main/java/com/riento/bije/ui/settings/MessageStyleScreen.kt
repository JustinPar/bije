package com.riento.bije.ui.settings

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.MessageStyle
import com.riento.bije.kit.presentation.RGB
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.MySettings
import com.riento.bije.kit.store.observeSettings
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.conversation.MarkdownText
import com.riento.bije.ui.conversation.color
import com.riento.bije.ui.conversation.family
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Radius
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch

/** Colours offered without typing a code (Android has no system colour picker). */
private val SWATCHES = listOf(
    "#1F4FFF", "#0B6E4F", "#7B2CBF", "#C2185B", "#D84315", "#F9A825", "#00838F", "#37474F",
    "#000000", "#FFFFFF", "#FFE0E6", "#E3F2FD", "#E8F5E9", "#FFF8E1", "#F3E5F5", "#ECEFF1",
)

/** « Style de mes bulles » (iPhone `MessageStyleView`). */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun MessageStyleScreen(live: LiveSession, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val palette = Bije.palette
    var bubble by remember { mutableStateOf(MessageStyle.presets[0].bubble) }
    var text by remember { mutableStateOf(MessageStyle.presets[0].text) }
    var typeface by remember { mutableStateOf(MessageStyle.Typeface.STANDARD) }
    var hasCustom by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    val settings by remember { live.store.observeSettings() }.collectAsStateWithLifecycle(MySettings())
    val draft = MessageStyle(bubble, text, typeface)

    fun apply(style: MessageStyle) {
        bubble = style.bubble; text = style.text; typeface = style.typeface
    }
    LaunchedEffect(Unit) {
        live.store.user(live.me)?.let(MessageStyle::of)?.let { apply(it); hasCustom = true }
    }
    // Written at once by the session; a refused change comes back with an error.
    fun showOthers(show: Boolean) {
        scope.launch {
            try {
                live.updateSettings(showOthersStyles = show)
            } catch (e: Exception) {
                Toast.makeText(context, UserFacingError.message(e), Toast.LENGTH_LONG).show()
            }
        }
    }
    fun save(style: MessageStyle?) {
        busy = true
        scope.launch {
            try {
                live.setMessageStyle(style)
                onBack()
            } catch (e: Exception) {
                Toast.makeText(context, UserFacingError.messageStyleMessage(e), Toast.LENGTH_LONG).show()
            }
            busy = false
        }
    }

    Scaffold(topBar = { BackBar("Style de mes bulles", onBack) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).testTag("messageStyle")) {
            Box(Modifier.fillMaxWidth().padding(Spacing.l), contentAlignment = Alignment.CenterEnd) {
                Box(
                    Modifier.background(bubble.color(), RoundedCornerShape(Radius.bubble)).padding(horizontal = Spacing.m, vertical = Spacing.s)
                        .semantics(mergeDescendants = true) { contentDescription = "Aperçu : Coucou, on se voit samedi ?" },
                ) { MarkdownText("Coucou, on se voit **samedi** ?", text.color(), text.color(), true, emptyList(), typeface.family()) }
            }
            SectionHeader("Modèles")
            LazyRow(Modifier.padding(horizontal = Spacing.l), horizontalArrangement = Arrangement.spacedBy(Spacing.m)) {
                itemsIndexed(MessageStyle.presets) { index, preset ->
                    Box(
                        Modifier.size(Sizes.minTapTarget).background(preset.bubble.color(), CircleShape)
                            .border(1.dp, MaterialTheme.colorScheme.onSurface.copy(alpha = 0.15f), CircleShape)
                            .clickable { apply(preset) }.semantics { contentDescription = "Modèle ${index + 1}" },
                        contentAlignment = Alignment.Center,
                    ) { Text("Aa", color = preset.text.color(), fontWeight = FontWeight.SemiBold, fontFamily = preset.typeface.family()) }
                }
            }
            SectionHeader("Couleurs")
            ColorChoice("Fond de la bulle", bubble) { bubble = it }
            ColorChoice("Texte", text) { text = it }
            SectionHeader("Police")
            MessageStyle.Typeface.entries.forEach { face ->
                Row(Modifier.fillMaxWidth().clickable { typeface = face }.padding(horizontal = Spacing.s), verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(typeface == face, { typeface = face })
                    Text(face.label, fontFamily = face.family())
                }
            }
            if (!draft.isReadable) {
                Text(
                    "Contraste insuffisant : choisis un texte plus clair ou plus foncé que le fond.",
                    Modifier.padding(horizontal = Spacing.l, vertical = Spacing.s), color = palette.failure,
                )
            }
            Button(
                { save(draft) }, Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).heightIn(min = Sizes.minTapTarget).testTag("messageStyle.save"),
                enabled = !busy && draft.isReadable, colors = ButtonDefaults.buttonColors(containerColor = palette.primary),
            ) { Text("Enregistrer") }
            if (hasCustom) TextButton({ save(null) }, Modifier.padding(horizontal = Spacing.s), enabled = !busy) { Text("Revenir au style par défaut", color = palette.failure) }
            SectionFooter("Tes messages gardent ce style chez ceux qui affichent les styles des autres.")
            // Hidden until the server answered, and on a server older than settings.
            if (settings.supported) {
                Row(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.m), verticalAlignment = Alignment.CenterVertically) {
                    Text("Afficher les styles des autres", Modifier.weight(1f))
                    Switch(settings.values.showOthersStyles, ::showOthers, Modifier.testTag("messageStyle.showOthers"))
                }
                SectionFooter(
                    "Désactivé par défaut. Chaque conversation peut avoir son propre choix, dans ses infos. " +
                        "Ce réglage s'applique à tous tes appareils.",
                )
            }
            Box(Modifier.padding(bottom = Spacing.xl))
        }
    }
}

/** A colour: swatches, plus a hex code field for any other one. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ColorChoice(title: String, value: RGB, onChange: (RGB) -> Unit) {
    var hex by remember(value) { mutableStateOf(value.hex) }
    Column(Modifier.padding(horizontal = Spacing.l, vertical = Spacing.s)) {
        Text(title, fontWeight = FontWeight.SemiBold)
        FlowRow(Modifier.padding(vertical = Spacing.s), horizontalArrangement = Arrangement.spacedBy(Spacing.s), verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
            SWATCHES.forEach { code ->
                val rgb = RGB.fromHex(code)!!
                val selected = rgb.hex == value.hex
                Box(
                    Modifier.size(36.dp).background(rgb.color(), CircleShape)
                        .border(if (selected) 3.dp else 1.dp, if (selected) Bije.palette.primary else Color.Gray.copy(alpha = 0.4f), CircleShape)
                        .clickable { onChange(rgb) }.semantics { contentDescription = "$title $code" },
                )
            }
        }
        OutlinedTextField(
            hex, { typed -> hex = typed; RGB.fromHex(typed.trim())?.let(onChange) }, Modifier.fillMaxWidth(),
            label = { Text("Code couleur (#RRVVBB)") }, singleLine = true,
        )
    }
}
