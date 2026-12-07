package com.riento.bije.ui.bijoux

import android.widget.Toast
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EventAvailable
import androidx.compose.material.icons.filled.NorthEast
import androidx.compose.material.icons.filled.NotificationsNone
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.EventBusy
import androidx.compose.material.icons.outlined.Place
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.VerticalDivider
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.calendar.CalendarFollower
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.presentation.CalendarSync
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.kit.store.observeBijou
import com.riento.bije.kit.store.observeCalendarLink
import com.riento.bije.kit.store.observeConversationDetails
import com.riento.bije.kit.store.observeUsers
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant

/** The banner's height on the detail page (the pill adds half its own). */
private val BANNER_HEIGHT = 200.dp

/** What the detail page shows, in one value. */
data class BijouDetailContent(
    val bijou: BijouDto,
    val me: String,
    val users: Map<String, UserRecord> = emptyMap(),
    /** I am a member of its discussion. */
    val member: Boolean = false,
    val now: Instant = Instant.now(),
    /** Just answered: the discussion comes with the next sync. */
    val waitingForDiscussion: Boolean = false,
    /** 📅 put it in this phone's calendar, and the event follows it (#255). */
    val inCalendar: Boolean = false,
) {
    fun name(id: String): String = users[id]?.displayName ?: "Quelqu'un"
}

interface BijouDetailActions {
    fun back()
    fun openDiscussion()
    fun openDiscussionSettings()
    fun edit()
    fun share()
    fun invite()
    fun addToCalendar()
    fun removeFromCalendar()
    fun openMap(location: String)
    suspend fun respond(status: String)
    /** An organizer takes someone off the Bijou (#271); the page follows the stored Bijou. */
    suspend fun uninvite(userId: String)
    fun error(error: Throwable)
}

/**
 * The page of a Bijou (iPhone `BijouView`), in the order of the spec: banner with its date leaf, name, organizers,
 * date and place, the big « 💬 Discussion Bijou », my answer with 📅 and ↗ (an organizer: « ＋ Inviter » and
 * « ↗ Partager »), the description, the counters (a tap lists the people), the faces, then for an organizer the
 * read-only settings (the pencil on the banner edits; organizers and cancelling are in the edit form). A Bijou that becomes invisible closes the page.
 */
@Composable
fun BijouScreen(
    live: LiveSession,
    bijouId: String,
    onOpenConversation: (String) -> Unit,
    onOpenDetails: (String) -> Unit,
    onEdit: (BijouDto) -> Unit,
    onShare: (BijouDto) -> Unit,
    onInvite: (BijouDto) -> Unit,
    onBack: () -> Unit,
    calendar: CalendarFollower,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val bijou by remember(bijouId) { live.store.observeBijou(bijouId) }.collectAsStateWithLifecycle(null)
    val users by remember { live.store.observeUsers() }.collectAsStateWithLifecycle(emptyMap())
    val unavailable by live.bijoux.unavailable.collectAsStateWithLifecycle()
    var refreshed by remember(bijouId) { mutableStateOf(false) }
    var failed by remember(bijouId) { mutableStateOf<String?>(null) }
    var gone by remember(bijouId) { mutableStateOf(false) }
    var waiting by remember(bijouId) { mutableStateOf(false) }
    val conversationId = bijou?.conversationId
    val details by remember(conversationId) {
        conversationId?.let { live.store.observeConversationDetails(it, live.me) } ?: kotlinx.coroutines.flow.flowOf(null)
    }.collectAsStateWithLifecycle(null)
    val onError: (Throwable) -> Unit = { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
    val link by remember(bijouId) { live.store.observeCalendarLink(bijouId) }.collectAsStateWithLifecycle(null)
    val calendarActions = rememberBijouCalendar(live, calendar, bijou)
    // An event deleted by hand meanwhile is forgotten; one another device put in this calendar is taken over.
    LaunchedEffect(bijouId, bijou != null) {
        calendar.wake()
        bijou?.let { b -> withContext(Dispatchers.IO) { runCatching { calendar.syncer(live).attachIfPresent(b) } } }
    }

    suspend fun refresh() {
        suspendRunCatching { live.bijoux.refresh(bijouId) }
            .onSuccess { if (it == null) gone = true; failed = null }
            .onFailure { failed = UserFacingError.message(it) }
        refreshed = true
    }
    LaunchedEffect(bijouId) { refresh() }
    LaunchedEffect(bijouId in unavailable) { if (bijouId in unavailable) gone = true }
    // Just answered: open the discussion once the sync brought it, or say it is late.
    LaunchedEffect(waiting, details != null) {
        if (!waiting) return@LaunchedEffect
        val id = conversationId ?: return@LaunchedEffect
        if (details?.me != null) {
            waiting = false
            onOpenConversation(id)
            return@LaunchedEffect
        }
        live.syncNow()
        delay(10_000)
        if (waiting) {
            waiting = false
            Toast.makeText(context, "La discussion n'est pas encore arrivée. Réessaie dans un instant.", Toast.LENGTH_LONG).show()
        }
    }

    val current = bijou
    when {
        current != null -> BijouDetail(
            BijouDetailContent(
                current, live.me, users, member = details?.me != null, now = live.bijoux.clock(), waitingForDiscussion = waiting,
                inCalendar = link != null,
            ),
            object : BijouDetailActions {
                override fun back() = onBack()
                override fun openDiscussion() {
                    if (details?.me != null) onOpenConversation(current.conversationId) else waiting = true
                }
                override fun openDiscussionSettings() = onOpenDetails(current.conversationId)
                override fun edit() = onEdit(current)
                override fun share() = onShare(current)
                override fun invite() = onInvite(current)
                override fun addToCalendar() = calendarActions.add()
                override fun removeFromCalendar() = calendarActions.remove()
                override fun openMap(location: String) { CalendarIntents.openMap(context, location) }
                override suspend fun respond(status: String) = live.bijoux.respond(current, status)
                override suspend fun uninvite(userId: String) { live.bijoux.uninvite(current.id, userId) }
                override fun error(error: Throwable) = onError(error)
            },
        )
        refreshed && failed != null -> Placeholder(onBack) {
            Text(failed!!, color = Bije.palette.secondaryText)
            TextButton({ scope.launch { refresh() } }) { Text("Réessayer") }
        }
        else -> Placeholder(onBack) { if (!gone) CircularProgressIndicator() }
    }
    if (gone) {
        AlertDialog(
            {}, confirmButton = { TextButton({ gone = false; onBack() }) { Text("OK") } },
            title = { Text(BijouRules.UNAVAILABLE) }, modifier = Modifier.testTag("bijou.gone"),
        )
    }
}

@Composable
private fun Placeholder(onBack: () -> Unit, content: @Composable () -> Unit) {
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        BackButton(onBack, Modifier.padding(Spacing.s))
        Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) { content() }
    }
}

@Composable
private fun BackButton(onBack: () -> Unit, modifier: Modifier = Modifier, overBanner: Boolean = false) {
    IconButton(
        onBack, modifier.semantics { contentDescription = "Retour" },
        colors = if (overBanner) IconButtonDefaults.iconButtonColors(containerColor = Color.Black.copy(alpha = 0.35f), contentColor = Color.White)
        else IconButtonDefaults.iconButtonColors(),
    ) { Icon(Icons.AutoMirrored.Filled.ArrowBack, null) }
}

/** The organizer's pencil, over the banner's top-right corner. */
@Composable
private fun EditButton(onClick: () -> Unit, modifier: Modifier = Modifier) {
    IconButton(
        onClick, modifier.testTag("bijou.edit").semantics { contentDescription = "Modifier le Bijou" },
        colors = IconButtonDefaults.iconButtonColors(containerColor = Color.Black.copy(alpha = 0.35f), contentColor = Color.White),
    ) { Icon(Icons.Filled.Edit, null, Modifier.size(20.dp)) }
}

/** « Tu es l'organisateur » / « co-organisateur »: a discreet tinted pill with a star, for organizers only. */
@Composable
private fun OrganizerCallout(owner: Boolean) {
    val color = Bije.palette.accent
    Row(
        Modifier.clip(RoundedCornerShape(50)).background(color.copy(alpha = 0.14f)).padding(horizontal = Spacing.s, vertical = Spacing.xs)
            .testTag("bijou.organizerCallout"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.xs),
    ) {
        Icon(Icons.Filled.Star, null, Modifier.size(16.dp), tint = color)
        Text(
            if (owner) "Tu es l'organisateur de ce Bijou" else "Tu es co-organisateur de ce Bijou",
            style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold, color = color,
        )
    }
}

@Composable
fun BijouDetail(content: BijouDetailContent, actions: BijouDetailActions) {
    val bijou = content.bijou
    val me = content.me
    val organizer = BijouRules.isOrganizer(bijou, me)
    val open = BijouRules.canRespond(bijou, content.now)
    var people by remember { mutableStateOf(false) }
    val scroll = rememberScrollState()
    // The bar comes before the round button would sit on the date leaf.
    val bannerPx = with(androidx.compose.ui.platform.LocalDensity.current) { (BANNER_HEIGHT - 64.dp).roundToPx() }
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding().testTag("bijou.page")) {
        Column(Modifier.fillMaxSize().verticalScroll(scroll)) {
            BijouBanner(bijou.banner, bijou.startsAt, BANNER_HEIGHT, showsPill = true)
            Column(
                Modifier.fillMaxWidth().padding(horizontal = Spacing.l).padding(top = Spacing.m, bottom = Spacing.xl).navigationBarsPadding(),
                verticalArrangement = Arrangement.spacedBy(Spacing.l),
            ) {
                Header(content, organizer, open, actions)
                DiscussionButton(content, actions)
                if (open) ActionRow(content, organizer, actions)
                bijou.description?.trim()?.takeIf { it.isNotEmpty() }?.let {
                    Text(it, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.testTag("bijou.description"))
                }
                Counters(bijou) { people = true }
                Faces(content)
                if (content.member && !organizer) DiscussionSettingsRow(actions::openDiscussionSettings)
                if (organizer) SettingsBlock(bijou)
            }
        }
        // Over the banner, a round button; once it has scrolled away, a bar with the name, so nothing runs under it.
        if (scroll.value < bannerPx) {
            BackButton(actions::back, Modifier.padding(Spacing.s), overBanner = true)
            if (organizer && open) EditButton(actions::edit, Modifier.align(Alignment.TopEnd).padding(Spacing.s))
        } else {
            Surface(Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.background, shadowElevation = 2.dp) {
                Row(Modifier.padding(Spacing.xs), verticalAlignment = Alignment.CenterVertically) {
                    BackButton(actions::back)
                    Text(bijou.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
    if (people) BijouPeopleSheet(bijou, content.users, me, content.now, actions::uninvite, actions::error) { people = false }
}

@Composable
private fun Header(content: BijouDetailContent, organizer: Boolean, open: Boolean, actions: BijouDetailActions) {
    val bijou = content.bijou
    val palette = Bije.palette
    Column(verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
        Column(verticalArrangement = Arrangement.spacedBy(Spacing.xxs)) {
            Text(
                bijou.title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold,
                modifier = Modifier.semantics { heading() }.testTag("bijou.title"),
            )
            Text(
                BijouRules.organizersLine(bijou.organizerIds.map(content::name), bijou.visibility),
                style = MaterialTheme.typography.bodyMedium, color = palette.secondaryText,
            )
        }
        if (organizer) OrganizerCallout(owner = bijou.ownerId == content.me)
        if (bijou.cancelledAt != null) {
            BijouTag("Annulé", BijouRules.TagTone.Neutral, Modifier.testTag("bijou.cancelled"), struck = true)
        } else if (!open) {
            BijouRules.tag(bijou.status, cancelled = false, past = true)?.let { BijouTag(it, BijouRules.TagTone.of(bijou.status, false)) }
        }
        Column(verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                InfoLine(Icons.Outlined.Schedule, BijouRules.dateLine(bijou.startsAt, bijou.endsAt, content.now), Modifier.weight(1f))
                // The organizer's action row has no room for 📅: it sits by the date.
                if (open && organizer) CalendarButton(content.inCalendar, actions, compact = true)
            }
            bijou.location?.trim()?.takeIf { it.isNotEmpty() }?.let { place ->
                InfoLine(
                    Icons.Outlined.Place, place, Modifier.clickable(role = Role.Button) { actions.openMap(place) }.testTag("bijou.location"),
                    color = palette.accent,
                )
            }
        }
    }
}

@Composable
private fun InfoLine(icon: ImageVector, text: String, modifier: Modifier = Modifier, color: Color = MaterialTheme.colorScheme.onSurface) {
    Row(modifier.heightIn(min = 28.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s)) {
        Icon(icon, null, Modifier.size(20.dp), tint = Bije.palette.secondaryText)
        Text(text, style = MaterialTheme.typography.bodyLarge, color = color)
    }
}

@Composable
private fun DiscussionButton(content: BijouDetailContent, actions: BijouDetailActions) {
    val palette = Bije.palette
    val enabled = BijouRules.canOpenDiscussion(content.bijou.status) || content.member
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
        Button(
            actions::openDiscussion, Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("bijou.discussion"),
            enabled = enabled && !content.waitingForDiscussion, shape = BUTTON_SHAPE,
            colors = ButtonDefaults.buttonColors(
                containerColor = palette.primary, contentColor = palette.onBrand,
                disabledContainerColor = palette.placeholder, disabledContentColor = palette.secondaryText,
            ),
        ) {
            if (content.waitingForDiscussion) {
                CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = palette.onBrand)
                Spacer(Modifier.width(Spacing.s))
            }
            Text("💬 Discussion Bijou", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
        }
        // « Réponds pour rejoindre »: only while an answer is still possible (not on a past or cancelled Bijou).
        if (!enabled && BijouRules.canRespond(content.bijou, content.now)) {
            Text(BijouRules.DISCUSSION_HELP, style = MaterialTheme.typography.bodySmall, color = palette.secondaryText, modifier = Modifier.testTag("bijou.discussionHint"))
        }
    }
}

/**
 * A guest: my answer, 📅 and ↗ (when sharing is allowed). An organizer: my answer, « ＋ Inviter » and « ↗ Partager »
 * (📅 sits by the date).
 */
@Composable
private fun ActionRow(content: BijouDetailContent, organizer: Boolean, actions: BijouDetailActions) {
    val bijou = content.bijou
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(Spacing.s)) {
        BijouResponseButton(
            bijou, content.me, compact = false, onRespond = actions::respond, onError = actions::error, modifier = Modifier.weight(1f),
        )
        if (organizer) {
            GreyButton(Icons.Filled.Add, "Inviter", "bijou.invite", actions::invite)
            GreyButton(Icons.Filled.NorthEast, "Partager", "bijou.share", actions::share)
        } else {
            CalendarButton(content.inCalendar, actions, compact = false)
            if (BijouRules.canShare(bijou, content.me, content.now)) {
                SmallGreyButton(Icons.Filled.NorthEast, "Partager", "bijou.share", actions::share)
            }
        }
    }
}

/** « ＋ Inviter », « ↗ Partager »: drawn icons, so the sign sits on the text's line. */
@Composable
private fun GreyButton(icon: ImageVector, text: String, tag: String, onClick: () -> Unit) {
    Button(
        onClick, Modifier.fillMaxHeight().heightIn(min = 48.dp).testTag(tag), shape = BUTTON_SHAPE,
        colors = ButtonDefaults.buttonColors(containerColor = Bije.palette.placeholder, contentColor = MaterialTheme.colorScheme.onSurface),
        contentPadding = PaddingValues(start = Spacing.s, end = Spacing.m),
    ) {
        Icon(icon, null, Modifier.size(18.dp))
        Spacer(Modifier.width(Spacing.xs))
        Text(text, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

@Composable
private fun SmallGreyButton(icon: ImageVector, label: String, tag: String, onClick: () -> Unit) {
    Surface(
        onClick, Modifier.size(48.dp).testTag(tag).semantics { contentDescription = label }, shape = BUTTON_SHAPE,
        color = Bije.palette.placeholder, contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Box(contentAlignment = Alignment.Center) { Icon(icon, null, Modifier.size(22.dp)) }
    }
}

/**
 * 📅: « Ajouter à mon agenda », or once added « Dans mon agenda » (filled, in the accent colour) whose tap offers
 * « Retirer de mon agenda ». [compact]: the organizer's icon by the date; otherwise a grey square of the action row.
 */
@Composable
private fun CalendarButton(inCalendar: Boolean, actions: BijouDetailActions, compact: Boolean) {
    val palette = Bije.palette
    var menu by remember { mutableStateOf(false) }
    val label = if (inCalendar) CalendarSync.IN_CALENDAR else CalendarSync.ADD
    val icon = if (inCalendar) Icons.Filled.EventAvailable else Icons.Outlined.CalendarMonth
    val onClick = { if (inCalendar) menu = true else actions.addToCalendar() }
    Box {
        if (compact) {
            IconButton(onClick, Modifier.size(40.dp).testTag("bijou.calendar").semantics { contentDescription = label }) {
                Icon(icon, null, tint = palette.accent)
            }
        } else {
            Surface(
                onClick, Modifier.size(48.dp).testTag("bijou.calendar").semantics { contentDescription = label }, shape = BUTTON_SHAPE,
                color = if (inCalendar) palette.accent.copy(alpha = 0.14f) else palette.placeholder,
                contentColor = if (inCalendar) palette.accent else MaterialTheme.colorScheme.onSurface,
            ) {
                Box(contentAlignment = Alignment.Center) { Icon(icon, null, Modifier.size(22.dp)) }
            }
        }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem(
                { Text(CalendarSync.REMOVE) }, { menu = false; actions.removeFromCalendar() },
                leadingIcon = { Icon(Icons.Outlined.EventBusy, null) }, modifier = Modifier.testTag("bijou.calendarRemove"),
            )
        }
    }
}

/** « 8 participent · 3 peut-être · 5 sans réponse », in three columns; a tap lists the people by answer. */
@Composable
private fun Counters(bijou: BijouDto, onClick: () -> Unit) {
    val palette = Bije.palette
    val numbers = listOf(bijou.counts.going, bijou.counts.maybe, bijou.counts.invited)
    val words = BijouRules.counterLabels(bijou.counts)
    Row(
        Modifier.fillMaxWidth().height(IntrinsicSize.Min).clip(RoundedCornerShape(12.dp)).border(BorderStroke(1.dp, palette.placeholder), RoundedCornerShape(12.dp))
            .clickable(role = Role.Button, onClickLabel = "Voir les réponses", onClick = onClick).padding(vertical = Spacing.s)
            .clearAndSetSemantics { contentDescription = BijouRules.countsLine(bijou.counts) }.testTag("bijou.counts"),
    ) {
        numbers.forEachIndexed { index, number ->
            if (index > 0) VerticalDivider(Modifier.padding(vertical = Spacing.xs), color = palette.placeholder)
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text("$number", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Text(words[index], style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
            }
        }
    }
}

@Composable
private fun Faces(content: BijouDetailContent) {
    val ids = BijouRules.goingFaces(content.bijou)
    if (ids.isEmpty()) return
    Row(
        Modifier.semantics(mergeDescendants = true) {}.testTag("bijou.faces"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
    ) {
        Box {
            ids.forEachIndexed { index, id ->
                Box(
                    Modifier.offset(x = (index * 20).dp).size(Sizes.bubbleAvatar + 3.dp).background(MaterialTheme.colorScheme.background, CircleShape),
                    contentAlignment = Alignment.Center,
                ) { Avatar(content.users[id], Sizes.bubbleAvatar) }
            }
            Spacer(Modifier.width((Sizes.bubbleAvatar + 3.dp) + ((ids.size - 1) * 20).dp))
        }
        Text(
            BijouRules.names(ids.map(content::name), content.bijou.counts.going, BijouRules.NamesVerb.Participate),
            style = MaterialTheme.typography.bodyMedium, color = Bije.palette.secondaryText, maxLines = 2, overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun DiscussionSettingsRow(onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = Spacing.xs).testTag("bijou.discussionSettings"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
    ) {
        Icon(Icons.Filled.NotificationsNone, null, Modifier.size(20.dp), tint = Bije.palette.secondaryText)
        Text("Réglages de la discussion", Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = Bije.palette.secondaryText)
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = Bije.palette.secondaryText)
    }
}

@Composable
private fun SectionLabel(text: String) = Text(
    text.uppercase(), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = Bije.palette.secondaryText,
    modifier = Modifier.semantics { heading() },
)

/** The read-only settings (changed in « Modifier le Bijou »). */
@Composable
private fun SettingsBlock(bijou: BijouDto) {
    val palette = Bije.palette
    Column(verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
        SectionLabel("Réglages du Bijou")
        Column(
            Modifier.fillMaxWidth().background(palette.placeholder, RoundedCornerShape(12.dp)).padding(Spacing.m)
                .semantics(mergeDescendants = true) {}.testTag("bijou.settingsBlock"),
            verticalArrangement = Arrangement.spacedBy(Spacing.xs),
        ) {
            val lines = if (bijou.isPublic) listOf("🌍 Public") else listOf(
                "🔒 Privé, sur invitation", if (bijou.guestsCanInvite) "👥 Les invités peuvent inviter" else "👥 Les invités ne peuvent pas inviter",
            )
            lines.forEach { Text(it, style = MaterialTheme.typography.bodyMedium, color = palette.secondaryText) }
        }
    }
}
