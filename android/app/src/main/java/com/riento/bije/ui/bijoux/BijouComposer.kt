package com.riento.bije.ui.bijoux

import android.graphics.BitmapFactory
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.media.ImagePreparer
import com.riento.bije.kit.model.BannerDto
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouForm
import com.riento.bije.kit.model.BijouSuggestionDto
import com.riento.bije.kit.model.Visibility
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.presentation.InviteGroups
import com.riento.bije.kit.session.BannerChange
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.kit.store.observeConversationDetails
import com.riento.bije.kit.store.observeConversationList
import com.riento.bije.kit.store.observeDirectory
import com.riento.bije.kit.store.observeGroupMembers
import com.riento.bije.ui.common.MemberPicker
import com.riento.bije.ui.common.PickerSectionTitle
import com.riento.bije.ui.common.groupPicker
import com.riento.bije.ui.common.memberPicker
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset

/** What the form makes: a new Bijou (from a conversation, a suggestion, or the tab), or an edit. */
sealed interface BijouComposerMode {
    /** [title]: written by « /bijou <titre> » (#267); [startsAt]: the moment the server read in its text (#319). */
    data class Create(
        val origin: String? = null, val suggestion: BijouSuggestionDto? = null, val title: String? = null, val startsAt: Instant? = null,
    ) : BijouComposerMode
    data class Edit(val bijou: BijouDto) : BijouComposerMode
}

/** The banner the form holds: the Bijou's own, a new photo (prepared JPEG), or none. */
sealed interface BannerChoice {
    data class Current(val banner: BannerDto?) : BannerChoice
    class New(val jpeg: ByteArray, val preview: ImageBitmap?) : BannerChoice
    data object Removed : BannerChoice
}

/** The form's fields, filled from [mode] (a suggestion: its name, start, place and the people who said yes). */
class BijouFormState(mode: BijouComposerMode, now: Instant, zone: ZoneId = ZoneId.systemDefault()) {
    val editing: BijouDto? = (mode as? BijouComposerMode.Edit)?.bijou
    private val suggestion = (mode as? BijouComposerMode.Create)?.suggestion
    var title by mutableStateOf(editing?.title ?: suggestion?.title ?: (mode as? BijouComposerMode.Create)?.title ?: "")
    var start by mutableStateOf<Instant?>(
        editing?.startsAt ?: suggestion?.startsAt?.takeIf { it.isAfter(now) }
            ?: (mode as? BijouComposerMode.Create)?.startsAt?.takeIf { it.isAfter(now) } ?: BijouRules.defaultStart(now, zone),
    )
    var hasEnd by mutableStateOf(editing?.endsAt != null)
    var end by mutableStateOf<Instant?>(editing?.endsAt)
    var location by mutableStateOf(editing?.location ?: suggestion?.location ?: "")
    var description by mutableStateOf(editing?.description ?: "")
    var isPublic by mutableStateOf(editing?.isPublic ?: false)
    var guestsCanInvite by mutableStateOf(editing?.guestsCanInvite ?: false)
    /** « Inviter tous les membres de … »: on by default, off from a suggestion (its people are checked instead). */
    var inviteAll by mutableStateOf(suggestion == null)
    var invited by mutableStateOf(suggestion?.yesUserIds?.toSet() ?: emptySet())
    var banner by mutableStateOf<BannerChoice>(BannerChoice.Current(editing?.banner))
    /** Errors show once « Créer » was touched. */
    var submitted by mutableStateOf(false)

    val endsAt: Instant? get() = if (hasEnd) end else null

    fun errors(now: Instant): List<BijouRules.FormError> =
        BijouRules.validate(title, start, endsAt, location, description, originalStartsAt = editing?.startsAt, now = now)

    fun form(): BijouForm = BijouForm(
        title = title, startsAt = start!!, endsAt = endsAt, location = location, description = description,
        visibility = if (isPublic) Visibility.PUBLIC else Visibility.PRIVATE, guestsCanInvite = !isPublic && guestsCanInvite,
    )

    fun bannerChange(): BannerChange = when (val b = banner) {
        is BannerChoice.Current -> BannerChange.Keep
        is BannerChoice.New -> BannerChange.Set(b.jpeg)
        BannerChoice.Removed -> BannerChange.Remove
    }
}

/**
 * « Nouveau Bijou » and « Modifier le Bijou » (iPhone `BijouComposerSheet`): banner, name, start (and an optional
 * end), place, description, public or not, whether guests may invite, and for a new one its guests. Errors show under
 * each field after the first « Créer ». The form keeps its `client_id`: a double tap or a retry makes one Bijou.
 */
@Composable
fun BijouComposer(
    live: LiveSession, mode: BijouComposerMode, onDone: (BijouDto) -> Unit, onDismiss: () -> Unit,
    onManageOrganizers: (BijouDto) -> Unit = {},
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state = remember(mode) { BijouFormState(mode, live.bijoux.clock()) }
    val clientId = rememberSaveable(mode.toString()) { live.bijoux.newClientId() }
    val origin = (mode as? BijouComposerMode.Create)?.origin
    val directory by remember { live.store.observeDirectory(live.me) }.collectAsStateWithLifecycle(emptyList())
    val originDetails by remember(origin) { origin?.let { live.store.observeConversationDetails(it, live.me) } ?: flowOf(null) }.collectAsStateWithLifecycle(null)
    var sending by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { suspendRunCatching { live.refreshDirectory() } }
    val originMembers = originDetails?.members?.filter { it.isPerson && it.id != live.me }?.map { it.id }.orEmpty()
    val originIsGroup = originDetails?.isGroup == true
    // From a direct conversation there is no « Inviter tous les membres »: the other person shows as a checked guest.
    var prefilled by remember { mutableStateOf(false) }
    LaunchedEffect(originDetails != null) {
        val d = originDetails ?: return@LaunchedEffect
        if (prefilled || d.isGroup || state.editing != null) return@LaunchedEffect
        prefilled = true
        state.invited = state.invited + originMembers
    }
    val people = MemberPicker.order(directory, leading = originMembers, excluded = setOf(live.me), humansOnly = true)
    // Whole conversations above the people (#248), only for a new Bijou: the origin has its own switch.
    val creating = mode is BijouComposerMode.Create
    val conversations by remember(creating) { if (creating) live.store.observeConversationList(live.me) else flowOf(emptyList()) }.collectAsStateWithLifecycle(emptyList())
    val groupMembers by remember(creating) { if (creating) live.store.observeGroupMembers(live.me) else flowOf(emptyMap()) }.collectAsStateWithLifecycle(emptyMap())
    val groups = InviteGroups.groups(conversations, groupMembers, directory, live.me, excludedConversations = setOfNotNull(origin))

    BijouFormScreen(
        state, people, originTitle = originDetails?.title?.takeIf { originIsGroup }, sending, live.bijoux.clock(), groups = groups,
        onPickBanner = { uri ->
            scope.launch {
                suspendRunCatching {
                    withContext(Dispatchers.Default) {
                        val jpeg = ImagePreparer.prepare(context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }).jpeg
                        BannerChoice.New(jpeg, BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)?.asImageBitmap())
                    }
                }.onSuccess { state.banner = it }.onFailure { android.widget.Toast.makeText(context, UserFacingError.message(it), android.widget.Toast.LENGTH_LONG).show() }
            }
        },
        onSubmit = {
            if (sending) return@BijouFormScreen
            sending = true
            scope.launch {
                try {
                    val editing = state.editing
                    val bijou = if (editing != null) {
                        live.bijoux.update(editing, state.form(), state.bannerChange())
                    } else {
                        live.bijoux.create(
                            state.form(), clientId, (state.banner as? BannerChoice.New)?.jpeg, originConversationId = origin,
                            inviteUserIds = state.invited.toList(), inviteOriginMembers = originIsGroup && state.inviteAll,
                            suggestionId = (mode as? BijouComposerMode.Create)?.suggestion?.id,
                        )
                    }
                    onDone(bijou)
                } catch (e: kotlinx.coroutines.CancellationException) {
                    throw e
                } catch (e: Exception) {
                    android.widget.Toast.makeText(context, UserFacingError.message(e), android.widget.Toast.LENGTH_LONG).show()
                } finally {
                    sending = false
                }
            }
        },
        onDismiss = onDismiss,
        onManageOrganizers = state.editing?.let { b -> { onManageOrganizers(b) } },
        onCancelBijou = state.editing?.let { b ->
            {
                scope.launch {
                    suspendRunCatching { live.bijoux.cancel(b.id) }
                        .onSuccess { onDismiss() }
                        .onFailure { android.widget.Toast.makeText(context, UserFacingError.message(it), android.widget.Toast.LENGTH_LONG).show() }
                }
            }
        },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BijouFormScreen(
    state: BijouFormState,
    people: List<UserRecord>,
    originTitle: String?,
    sending: Boolean,
    now: Instant,
    /** A new Bijou: my groups, a tap inviting all their members (#248). */
    groups: List<InviteGroups.Group> = emptyList(),
    onPickBanner: (android.net.Uri) -> Unit,
    onSubmit: () -> Unit,
    onDismiss: () -> Unit,
    /** Edit mode only: the bottom section, like « Supprimer le contact ». */
    onManageOrganizers: (() -> Unit)? = null,
    onCancelBijou: (() -> Unit)? = null,
) {
    val palette = Bije.palette
    var confirmCancel by remember { mutableStateOf(false) }
    val errors = if (state.submitted) state.errors(now) else emptyList()
    fun errorOf(vararg wanted: BijouRules.FormError) = errors.firstOrNull { it in wanted }?.message
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { it?.let(onPickBanner) }
    var pickingDate by remember { mutableStateOf<Boolean?>(null) }
    var pickingTime by remember { mutableStateOf<Boolean?>(null) }
    val creating = state.editing == null

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (creating) "Nouveau Bijou" else "Modifier le Bijou", fontWeight = FontWeight.SemiBold) },
                navigationIcon = { IconButton(onDismiss, Modifier.semantics { contentDescription = "Annuler" }) { Icon(Icons.Filled.Close, null) } },
                actions = {
                    TextButton(
                        {
                            state.submitted = true
                            if (state.errors(now).isEmpty()) onSubmit()
                        },
                        Modifier.testTag("bijouForm.submit"), enabled = !sending,
                    ) {
                        if (sending) CircularProgressIndicator(Modifier.padding(end = Spacing.xs).size(16.dp), strokeWidth = 2.dp)
                        Text(if (creating) "Créer" else "Enregistrer", fontWeight = FontWeight.SemiBold)
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize().imePadding().testTag("bijouForm")) {
            item("banner") { BannerField(state, onPick = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }) }
            item("title") {
                Field(
                    state.title, { state.title = it }, "Nom", "bijouForm.title", errorOf(BijouRules.FormError.TitleEmpty, BijouRules.FormError.TitleTooLong),
                    counter = "${state.title.trim().codePointCount(0, state.title.trim().length)}/${BijouRules.MAX_TITLE}",
                )
            }
            item("start") {
                DateTimeRow("Début", state.start, now, onDate = { pickingDate = true }, onTime = { pickingTime = true }, tag = "bijouForm.start")
                errorOf(BijouRules.FormError.StartMissing, BijouRules.FormError.StartPast, BijouRules.FormError.StartTooFar)?.let { ErrorText(it) }
            }
            item("end") {
                SwitchRow("Ajouter une fin", state.hasEnd, "bijouForm.hasEnd") { on ->
                    state.hasEnd = on
                    if (on && state.end == null) state.end = state.start?.plus(BijouRules.DEFAULT_LENGTH)
                }
                if (state.hasEnd) {
                    DateTimeRow("Fin", state.end, now, onDate = { pickingDate = false }, onTime = { pickingTime = false }, tag = "bijouForm.end")
                    errorOf(BijouRules.FormError.EndBeforeStart, BijouRules.FormError.EndTooFar)?.let { ErrorText(it) }
                }
            }
            item("location") { Field(state.location, { state.location = it }, "Lieu", "bijouForm.location", errorOf(BijouRules.FormError.LocationTooLong)) }
            item("description") {
                Field(state.description, { state.description = it }, "Description", "bijouForm.description", errorOf(BijouRules.FormError.DescriptionTooLong), minLines = 3)
            }
            item("visibility") {
                SectionHeader("Qui le voit")
                SwitchRow("Public", state.isPublic, "bijouForm.public") { state.isPublic = it }
                SectionFooter(if (state.isPublic) "Tout le monde sur Bije peut le voir et répondre." else "Seules les personnes invitées le voient.")
                if (!state.isPublic) SwitchRow("Les invités peuvent inviter", state.guestsCanInvite, "bijouForm.guestsCanInvite") { state.guestsCanInvite = it }
            }
            if (creating) {
                item("guests") {
                    SectionHeader("Invités")
                    if (originTitle != null) {
                        SwitchRow("Inviter tous les membres de $originTitle", state.inviteAll, "bijouForm.inviteAll") { state.inviteAll = it }
                    }
                    SectionFooter("Ils reçoivent une invitation et répondent quand ils veulent.")
                }
                if (groups.isNotEmpty()) {
                    item("groups-title") { PickerSectionTitle("Conversations") }
                    groupPicker(groups, state.invited, enabled = !sending, tagPrefix = "bijouForm.group.") { group ->
                        state.invited = InviteGroups.toggle(group, state.invited)
                    }
                    item("people-title") { PickerSectionTitle("Personnes") }
                }
                memberPicker(people, state.invited, enabled = !sending, tagPrefix = "bijouForm.guest.") { id ->
                    state.invited = if (id in state.invited) state.invited - id else state.invited + id
                }
            }
            if (!creating && (onManageOrganizers != null || onCancelBijou != null)) {
                item("danger") {
                    Column(Modifier.padding(top = Spacing.l)) {
                        onManageOrganizers?.let { manage ->
                            HorizontalDivider(color = palette.placeholder)
                            Row(
                                Modifier.fillMaxWidth().clickable(onClick = manage).heightIn(min = Sizes.minTapTarget).padding(horizontal = Spacing.l)
                                    .testTag("bijouForm.organizers"),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text("Gérer les organisateurs", Modifier.weight(1f), color = palette.accent, fontWeight = FontWeight.SemiBold)
                                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = palette.secondaryText)
                            }
                        }
                        onCancelBijou?.let {
                            HorizontalDivider(color = palette.placeholder)
                            Text(
                                "Annuler le Bijou",
                                Modifier.fillMaxWidth().clickable(enabled = !sending) { confirmCancel = true }.heightIn(min = Sizes.minTapTarget)
                                    .padding(horizontal = Spacing.l).wrapContentHeight(Alignment.CenterVertically).testTag("bijouForm.cancel"),
                                color = palette.failure, fontWeight = FontWeight.SemiBold,
                            )
                            HorizontalDivider(color = palette.placeholder)
                        }
                    }
                }
            }
            item("end-space") { Box(Modifier.navigationBarsPadding().padding(bottom = Spacing.xl)) }
        }
    }
    if (confirmCancel) {
        AlertDialog(
            { confirmCancel = false },
            confirmButton = {
                TextButton({ confirmCancel = false; onCancelBijou?.invoke() }, Modifier.testTag("bijouForm.cancel.confirm")) {
                    Text("Annuler le Bijou", color = palette.failure)
                }
            },
            dismissButton = { TextButton({ confirmCancel = false }) { Text("Ne pas annuler") } },
            title = { Text("Annuler le Bijou ?") },
            text = { Text("Les invités ne pourront plus répondre.") },
        )
    }
    pickingDate?.let { forStart ->
        val current = (if (forStart) state.start else state.end) ?: BijouRules.defaultStart(now)
        val zone = ZoneId.systemDefault()
        val dateState = rememberDatePickerState(current.atZone(zone).toLocalDate().atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli())
        DatePickerDialog(
            { pickingDate = null },
            confirmButton = {
                TextButton({
                    dateState.selectedDateMillis?.let { millis ->
                        val day = Instant.ofEpochMilli(millis).atZone(ZoneOffset.UTC).toLocalDate()
                        val picked = combine(day, current.atZone(zone).toLocalTime(), zone)
                        if (forStart) moveStart(state, picked) else state.end = picked
                    }
                    pickingDate = null
                }) { Text("OK") }
            },
            dismissButton = { TextButton({ pickingDate = null }) { Text("Annuler") } },
        ) { DatePicker(dateState) }
    }
    pickingTime?.let { forStart ->
        val current = (if (forStart) state.start else state.end) ?: BijouRules.defaultStart(now)
        val zone = ZoneId.systemDefault()
        val local = current.atZone(zone)
        val timeState = rememberTimePickerState(local.hour, local.minute, is24Hour = true)
        AlertDialog(
            { pickingTime = null },
            confirmButton = {
                TextButton({
                    val picked = combine(local.toLocalDate(), LocalTime.of(timeState.hour, timeState.minute), zone)
                    if (forStart) moveStart(state, picked) else state.end = picked
                    pickingTime = null
                }) { Text("OK") }
            },
            dismissButton = { TextButton({ pickingTime = null }) { Text("Annuler") } },
            text = { TimePicker(timeState) },
        )
    }
}

private fun combine(day: LocalDate, time: LocalTime, zone: ZoneId): Instant = day.atTime(time).atZone(zone).toInstant()

/** A new start moves the end along, so the Bijou keeps its length. */
private fun moveStart(state: BijouFormState, start: Instant) {
    val old = state.start
    val end = state.end
    if (old != null && end != null) state.end = end.plus(java.time.Duration.between(old, start))
    state.start = start
}

@Composable
private fun BannerField(state: BijouFormState, onPick: () -> Unit) {
    val palette = Bije.palette
    Box(
        Modifier.fillMaxWidth().padding(Spacing.l).height(150.dp).clip(RoundedCornerShape(16.dp)).clickable(onClick = onPick)
            .testTag("bijouForm.banner"),
    ) {
        when (val b = state.banner) {
            is BannerChoice.New -> b.preview?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
                ?: BannerPicture(null, null, Modifier.fillMaxSize())
            is BannerChoice.Current -> BannerPicture(b.banner, null, Modifier.fillMaxSize())
            BannerChoice.Removed -> BannerPicture(null, null, Modifier.fillMaxSize())
        }
        val hasPhoto = state.banner is BannerChoice.New || (state.banner as? BannerChoice.Current)?.banner != null
        Row(
            Modifier.align(Alignment.BottomEnd).padding(Spacing.s), horizontalArrangement = Arrangement.spacedBy(Spacing.s),
        ) {
            if (hasPhoto) {
                FilledTonalButton({ state.banner = BannerChoice.Removed }, colors = ButtonDefaults.filledTonalButtonColors(containerColor = Color.Black.copy(alpha = 0.45f), contentColor = Color.White)) {
                    Text("Retirer")
                }
            }
            FilledTonalButton(onPick, colors = ButtonDefaults.filledTonalButtonColors(containerColor = Color.Black.copy(alpha = 0.45f), contentColor = Color.White)) {
                Icon(Icons.Filled.PhotoCamera, null, Modifier.padding(end = Spacing.xs).height(18.dp))
                Text(if (hasPhoto) "Changer la photo" else "Ajouter une photo")
            }
        }
    }
}

@Composable
private fun Field(value: String, onChange: (String) -> Unit, label: String, tag: String, error: String?, counter: String? = null, minLines: Int = 1) {
    OutlinedTextField(
        value, onChange, Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag(tag),
        label = { Text(label) }, singleLine = minLines == 1, minLines = minLines, isError = error != null,
        supportingText = if (error != null || counter != null) ({
            Row(Modifier.fillMaxWidth()) {
                Text(error.orEmpty(), Modifier.weight(1f).testTag("$tag.error"), color = if (error != null) MaterialTheme.colorScheme.error else Color.Unspecified)
                counter?.let { Text(it, textAlign = TextAlign.End, color = Bije.palette.secondaryText) }
            }
        }) else null,
    )
}

@Composable
private fun ErrorText(text: String) = Text(
    text, Modifier.padding(horizontal = Spacing.l + Spacing.l, vertical = Spacing.xxs).testTag("bijouForm.dateError"),
    color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall,
)

/** « Début » / « Fin »: the day and the hour, each opening its picker. */
@Composable
private fun DateTimeRow(label: String, at: Instant?, now: Instant, onDate: () -> Unit, onTime: () -> Unit, tag: String) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).padding(horizontal = Spacing.l, vertical = Spacing.xs),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
    ) {
        Text(label, Modifier.weight(1f))
        FilledTonalButton(onDate, Modifier.testTag("$tag.date")) { Text(at?.let { BijouRules.fullDay(it, now) } ?: "Choisir") }
        FilledTonalButton(onTime, Modifier.testTag("$tag.time"), enabled = at != null) { Text(at?.let { BijouRules.hour(it, ZoneId.systemDefault()) } ?: "--") }
    }
}

@Composable
private fun SwitchRow(label: String, checked: Boolean, tag: String, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).padding(horizontal = Spacing.l),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, Modifier.weight(1f))
        Switch(checked, onChange, Modifier.testTag(tag))
    }
}
