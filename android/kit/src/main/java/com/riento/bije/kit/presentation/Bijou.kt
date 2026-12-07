package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.BijouCounts
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouResponseDto
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.model.Visibility
import java.net.URLEncoder
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.time.temporal.TemporalAdjusters

/**
 * Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md): the rules and texts every client shares
 * (`contract/cases/bijoux.json`), the rights, the badge and the calendar event of 📅. Port of BijeKit `Bijou.swift`
 * (without the `.ics`: Android hands the event to the calendar app). Days and months are written here in French,
 * never read from the system locale; every day computation uses the [ZoneId] it is given.
 */
object BijouRules {
    const val MAX_TITLE = 80
    const val MAX_LOCATION = 200
    const val MAX_DESCRIPTION = 2000

    /** How far ahead a Bijou may start (the server's 730 days) and how long it may last. */
    private val MAX_AHEAD: Duration = Duration.ofDays(730)
    private val MAX_LENGTH: Duration = Duration.ofDays(7)

    /** A Bijou without an end is over this long after its start. */
    private val PAST_AFTER: Duration = Duration.ofHours(6)

    /** 📅 without an end: the event lasts this long, like the Agenda Bije feed. */
    val DEFAULT_LENGTH: Duration = Duration.ofHours(2)

    /**
     * « 💎 Les 30 ans de Rob »: the list line and the quoted reply of a card (its fallback body starts with
     * « 💎 Bijou : <title> »).
     */
    fun preview(body: String): String {
        val first = body.substringBefore('\n')
        val prefix = "💎 Bijou : "
        return if (first.startsWith(prefix)) "💎 " + first.removePrefix(prefix) else first
    }

    /** « 💎 Les 30 ans de Rob ». */
    fun previewOf(title: String): String = "💎 $title"

    // Form

    enum class FormError(val code: String) {
        TitleEmpty("title_empty"),
        TitleTooLong("title_too_long"),
        StartMissing("start_missing"),
        StartPast("start_past"),
        StartTooFar("start_too_far"),
        EndBeforeStart("end_before_start"),
        EndTooFar("end_too_far"),
        LocationTooLong("location_too_long"),
        DescriptionTooLong("description_too_long");

        val message: String get() = message(this)
    }

    fun message(error: FormError): String = when (error) {
        FormError.TitleEmpty -> "Donne un nom au Bijou."
        FormError.TitleTooLong -> "$MAX_TITLE caractères au plus."
        FormError.StartMissing -> "Choisis le début."
        FormError.StartPast -> "Le début est déjà passé."
        FormError.StartTooFar -> "Le début doit être dans les 2 ans."
        FormError.EndBeforeStart -> "La fin doit être après le début."
        FormError.EndTooFar -> "Un Bijou dure 7 jours au plus."
        FormError.LocationTooLong -> "$MAX_LOCATION caractères au plus."
        FormError.DescriptionTooLong -> "$MAX_DESCRIPTION caractères au plus."
    }

    private fun length(text: String): Int = text.trim().let { it.codePointCount(0, it.length) }

    /**
     * The errors of a form, in the order title, start, end, location, description; empty when it can be sent. Same
     * rules as the server (trimmed fields, lengths in code points). An edit that leaves the start as it was
     * ([originalStartsAt]) is not blamed for a start that has since passed.
     */
    fun validate(
        title: String, startsAt: Instant?, endsAt: Instant?, location: String, description: String,
        originalStartsAt: Instant? = null, now: Instant = Instant.now(),
    ): List<FormError> = buildList {
        val titleLength = length(title)
        if (titleLength == 0) add(FormError.TitleEmpty) else if (titleLength > MAX_TITLE) add(FormError.TitleTooLong)
        if (startsAt == null) {
            add(FormError.StartMissing)
        } else {
            if (startsAt != originalStartsAt) {
                if (startsAt.isBefore(now)) add(FormError.StartPast) else if (startsAt.isAfter(now.plus(MAX_AHEAD))) add(FormError.StartTooFar)
            }
            if (endsAt != null) {
                if (!endsAt.isAfter(startsAt)) add(FormError.EndBeforeStart)
                else if (Duration.between(startsAt, endsAt) > MAX_LENGTH) add(FormError.EndTooFar)
            }
        }
        if (length(location) > MAX_LOCATION) add(FormError.LocationTooLong)
        if (length(description) > MAX_DESCRIPTION) add(FormError.DescriptionTooLong)
    }

    /** The form's start when it opens: the next full hour, plus one (« 20 h » at 18 h 40). */
    fun defaultStart(now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): Instant =
        now.atZone(zone).truncatedTo(ChronoUnit.HOURS).plusHours(2).toInstant()

    // Dates

    private val WEEKDAYS = listOf("lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche")
    private val MONTHS = listOf(
        "janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre",
    )
    private val PILL_DAYS = listOf("LUN", "MAR", "MER", "JEU", "VEN", "SAM", "DIM")

    private fun capitalized(text: String) = text.replaceFirstChar { it.uppercase() }

    /** « 21 h », « 21 h 30 », « 9 h 05 ». */
    fun hour(at: Instant, zone: ZoneId): String {
        val local = at.atZone(zone)
        return if (local.minute == 0) "${local.hour} h" else "${local.hour} h %02d".format(local.minute)
    }

    /** « samedi 24 octobre » (« 1er » for the first), the year when it is not [now]'s. */
    private fun day(at: Instant, now: Instant, zone: ZoneId): String {
        val local = at.atZone(zone)
        val day = if (local.dayOfMonth == 1) "1er" else local.dayOfMonth.toString()
        var text = "${WEEKDAYS[local.dayOfWeek.value - 1]} $day ${MONTHS[local.monthValue - 1]}"
        if (local.year != now.atZone(zone).year) text += " ${local.year}"
        return text
    }

    /** « Samedi 24 octobre » (+ year when it is not [now]'s): the form's date fields. */
    fun fullDay(at: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String = capitalized(day(at, now, zone))

    private fun dayDistance(at: Instant, now: Instant, zone: ZoneId): Long =
        ChronoUnit.DAYS.between(now.atZone(zone).toLocalDate(), at.atZone(zone).toLocalDate())

    /**
     * List and card line: « Aujourd'hui, 21 h 30 », « Demain, 9 h », « Hier, 18 h », « Samedi, 21 h » (within 6
     * days), « Samedi 8 novembre, 21 h » (+ year when it is another one).
     */
    fun whenLine(start: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val distance = dayDistance(start, now, zone)
        val day = when (distance) {
            0L -> "Aujourd'hui"
            1L -> "Demain"
            -1L -> "Hier"
            in -6L..6L -> capitalized(WEEKDAYS[start.atZone(zone).dayOfWeek.value - 1])
            else -> capitalized(day(start, now, zone))
        }
        return "$day, ${hour(start, zone)}"
    }

    /** The list row: the line, then « · 8 participent » when someone goes. */
    fun rowLabel(start: Instant, going: Int, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val line = whenLine(start, now, zone)
        return if (going > 0) "$line · ${goingLabel(going)}" else line
    }

    /**
     * Detail page: « Samedi 24 octobre, 21 h – 2 h » (end less than 24 h after the start), or
     * « Samedi 24 octobre, 21 h – lundi 26 octobre, 14 h ».
     */
    fun dateLine(start: Instant, end: Instant?, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val first = "${capitalized(day(start, now, zone))}, ${hour(start, zone)}"
        if (end == null || !end.isAfter(start)) return first
        if (Duration.between(start, end) < Duration.ofDays(1)) return "$first – ${hour(end, zone)}"
        return "$first – ${day(end, now, zone)}, ${hour(end, zone)}"
    }

    data class Pill(val weekday: String, val day: String) {
        /** « SAM 24 ». */
        val label: String get() = "$weekday $day"
    }

    /** The day pill: « SAM » and « 24 », in the device's zone. */
    fun pill(start: Instant, zone: ZoneId = ZoneId.systemDefault()): Pill {
        val local = start.atZone(zone)
        return Pill(PILL_DAYS[local.dayOfWeek.value - 1], local.dayOfMonth.toString())
    }

    /** Heading of an upcoming Bijou: « Aujourd'hui » (also for one that started earlier), « Cette semaine » (up to Sunday), then the month. */
    fun section(start: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        if (dayDistance(start, now, zone) <= 0) return "Aujourd'hui"
        val today = now.atZone(zone).toLocalDate()
        val nextMonday = today.with(TemporalAdjusters.next(java.time.DayOfWeek.MONDAY))
        val local = start.atZone(zone)
        if (local.toLocalDate().isBefore(nextMonday)) return "Cette semaine"
        val name = capitalized(MONTHS[local.monthValue - 1])
        return if (local.year == today.year) name else "$name ${local.year}"
    }

    /** Upcoming Bijoux under their headings ([section]), in the order given (soonest first). */
    data class ListSection(val title: String, val bijoux: List<BijouDto>)

    fun listSections(upcoming: List<BijouDto>, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): List<ListSection> {
        val sections = mutableListOf<ListSection>()
        for (bijou in upcoming) {
            val title = section(bijou.startsAt, now, zone)
            val last = sections.lastOrNull()
            if (last?.title == title) sections[sections.lastIndex] = last.copy(bijoux = last.bijoux + bijou) else sections += ListSection(title, listOf(bijou))
        }
        return sections
    }

    /** Over: the end has passed, or 6 hours after the start when there is no end. */
    fun isPast(start: Instant, end: Instant?, now: Instant): Boolean = !now.isBefore(end ?: start.plus(PAST_AFTER))

    // Labels

    /** « Aucun participant », « 1 participe », « 8 participent ». */
    fun goingLabel(count: Int): String = when (count) {
        0 -> "Aucun participant"
        1 -> "1 participe"
        else -> "$count participent"
    }

    enum class NamesVerb { Participate, IsKeen }

    /**
     * « Justin participe », « Justin et Gabou participent », « Justin, Gabou et 6 autres sont chauds ». [names] are
     * the first ones, [total] the number of people; beyond three people only the first two are named.
     */
    fun names(names: List<String>, total: Int, verb: NamesVerb): String {
        val count = maxOf(total, names.size)
        if (count == 0) return ""
        // Beyond three people, two names and « n autres » (« Justin, Gabou et 6 autres participent »).
        val names = if (count > 3) names.take(2) else names
        val others = count - names.size
        val subject = if (names.isEmpty()) {
            "$count personne${if (count == 1) "" else "s"}"
        } else {
            val tail = if (others > 0) "$others autre${if (others == 1) "" else "s"}" else names.last()
            val head = if (others > 0) names else names.dropLast(1)
            if (head.isEmpty()) tail else head.joinToString(", ") + " et " + tail
        }
        val plural = count > 1
        return when (verb) {
            NamesVerb.Participate -> "$subject ${if (plural) "participent" else "participe"}"
            NamesVerb.IsKeen -> "$subject ${if (plural) "sont chauds" else "est chaud"}"
        }
    }

    /**
     * The list tag: « Annulé », « ✓ J'y vais », « Peut-être », « Non » (#245, past or not like « Peut-être »),
     * « À répondre » (not once over), else null.
     */
    fun tag(myStatus: String?, cancelled: Boolean, past: Boolean): String? = when {
        cancelled -> "Annulé"
        myStatus == BijouStatus.GOING -> "✓ J'y vais"
        myStatus == BijouStatus.MAYBE -> "Peut-être"
        myStatus == BijouStatus.DECLINED -> "Non"
        myStatus == BijouStatus.INVITED && !past -> "À répondre"
        else -> null
    }

    /**
     * The colour of a list tag: pink for « À répondre », green for « ✓ J'y vais », grey otherwise (« Peut-être »,
     * « Non », and « Annulé » struck through).
     */
    enum class TagTone {
        Invite, Going, Neutral;

        companion object {
            fun of(myStatus: String?, cancelled: Boolean): TagTone = when {
                cancelled -> Neutral
                myStatus == BijouStatus.INVITED -> Invite
                myStatus == BijouStatus.GOING -> Going
                else -> Neutral
            }
        }
    }

    /** « 8 participent · 3 peut-être · 5 sans réponse » (the three always shown). */
    fun countsLine(counts: BijouCounts): String =
        "${counts.going} ${if (counts.going > 1) "participent" else "participe"} · ${counts.maybe} peut-être · ${counts.invited} sans réponse"

    /** The words under the detail page's three numbers. */
    fun counterLabels(counts: BijouCounts): List<String> =
        listOf(if (counts.going > 1) "participent" else "participe", "peut-être", "sans réponse")

    /** « Organisé par Tony · Privé », « Tony et Rob », « Tony, Rob et 2 autres ». */
    fun organizersLine(names: List<String>, visibility: String): String {
        val kind = if (visibility == Visibility.PUBLIC) "Public" else "Privé"
        if (names.isEmpty()) return kind
        val who = when (names.size) {
            1 -> names[0]
            2 -> "${names[0]} et ${names[1]}"
            else -> {
                val others = names.size - 2
                "${names[0]}, ${names[1]} et $others autre${if (others == 1) "" else "s"}"
            }
        }
        return "Organisé par $who · $kind"
    }

    /** The answer button: « Participer » until answered. */
    fun responseButton(status: String?): String = when (status) {
        BijouStatus.GOING -> "✓ Je participe ▾"
        BijouStatus.MAYBE -> "Peut-être ▾"
        BijouStatus.DECLINED -> "Non ▾"
        else -> "Participer"
    }

    /** The answers of the response menu, « Non » left out for the owner. */
    fun responseChoices(b: BijouDto, me: String): List<String> =
        if (canDecline(b, me)) listOf(BijouStatus.GOING, BijouStatus.MAYBE, BijouStatus.DECLINED) else listOf(BijouStatus.GOING, BijouStatus.MAYBE)

    /** « Je participe », « Peut-être », « Non », « Sans réponse ». */
    fun choiceLabel(status: String): String = when (status) {
        BijouStatus.GOING -> "Je participe"
        BijouStatus.MAYBE -> "Peut-être"
        BijouStatus.DECLINED -> "Non"
        else -> "Sans réponse"
    }

    /** An organizer who is not the owner loses the role by answering « Non »: confirmed first. */
    fun declineNeedsConfirmation(b: BijouDto, me: String): Boolean = b.ownerId != me && me in b.organizerIds

    const val DECLINE_CONFIRMATION = "Tu ne seras plus organisateur de ce Bijou."
    const val DECLINE_CONFIRM_BUTTON = "Répondre Non"
    /** An answer refused: the Bijou is over or cancelled. */
    const val CLOSED = "Ce Bijou n'accepte plus de réponses."
    /** Any other action refused (invite, share, edit, cancel). */
    const val ENDED = "Ce Bijou est terminé ou annulé."
    const val UNAVAILABLE = "Ce Bijou n'est plus disponible."
    const val UNSUPPORTED = "Le serveur ne gère pas encore les Bijoux."
    const val HIDDEN_CARD = "🔒 Sur invitation"
    const val HIDDEN_CARD_HELP = "Demande à un organisateur de t'inviter"
    const val DISCUSSION_HELP = "Réponds pour rejoindre la discussion"
    const val NO_CALENDAR_APP = "Aucune app d'agenda sur ce téléphone."

    /** The discussion opens to those who answered « Je participe » or « Peut-être » (its members). */
    fun canOpenDiscussion(status: String?): Boolean = status == BijouStatus.GOING || status == BijouStatus.MAYBE

    /** The people by answer: « Je participe », « Peut-être », « Sans réponse », « Non », empty ones left out. */
    data class PeopleSection(val status: String, val userIds: List<String>) {
        val title: String get() = choiceLabel(status)
    }

    fun peopleSections(responses: List<BijouResponseDto>): List<PeopleSection> =
        listOf(BijouStatus.GOING, BijouStatus.MAYBE, BijouStatus.INVITED, BijouStatus.DECLINED).mapNotNull { status ->
            responses.filter { it.status == status }.map { it.userId }.takeIf { it.isNotEmpty() }?.let { PeopleSection(status, it) }
        }

    /** The faces under the counters: the first three who go (like the card's `going_preview`). */
    fun goingFaces(b: BijouDto): List<String> = b.responses.filter { it.status == BijouStatus.GOING }.take(3).map { it.userId }

    /**
     * « 💎 Tony a créé un Bijou », « 💎 Bijou partagé par Tony », and for my own cards « 💎 Tu as créé un Bijou »,
     * « 💎 Tu as partagé un Bijou ». [header] is the card's (`created` when absent).
     */
    fun cardHeader(header: String?, authorName: String, mine: Boolean): String {
        val shared = header == "shared"
        if (mine) return if (shared) "💎 Tu as partagé un Bijou" else "💎 Tu as créé un Bijou"
        return if (shared) "💎 Bijou partagé par $authorName" else "💎 $authorName a créé un Bijou"
    }

    // Rights

    fun isOrganizer(b: BijouDto, me: String): Boolean = b.ownerId == me || me in b.organizerIds

    /** Answering: neither cancelled nor over. */
    fun canRespond(b: BijouDto, now: Instant = Instant.now()): Boolean = b.cancelledAt == null && !b.isOver(now)

    /**
     * Inviting and sharing (one right): a public Bijou, an organizer, or, when guests may invite, someone invited who
     * has not said « Non ». Never once cancelled or over.
     */
    fun canInvite(b: BijouDto, me: String, now: Instant = Instant.now()): Boolean {
        if (!canRespond(b, now)) return false
        if (b.isPublic || isOrganizer(b, me)) return true
        return b.guestsCanInvite && b.status in setOf(BijouStatus.INVITED, BijouStatus.GOING, BijouStatus.MAYBE)
    }

    fun canShare(b: BijouDto, me: String, now: Instant = Instant.now()): Boolean = canInvite(b, me, now)

    /** Editing, cancelling and managing: the organizers, until it is cancelled or over. */
    fun canManage(b: BijouDto, me: String, now: Instant = Instant.now()): Boolean = isOrganizer(b, me) && canRespond(b, now)

    /**
     * « Désinviter » on [userId] in the people list (#271): an organizer, on anyone but the owner and themselves,
     * until the Bijou is cancelled or over. A « Non » on a public Bijou is already all it would do (404).
     */
    fun canUninvite(b: BijouDto, me: String, userId: String, now: Instant = Instant.now()): Boolean =
        canManage(b, me, now) && userId != b.ownerId && userId != me &&
            !(b.visibility == Visibility.PUBLIC && b.responses.any { it.userId == userId && it.status == BijouStatus.DECLINED })

    /** Only someone who said « Je participe » or « Peut-être » is told, so only they are confirmed first. */
    fun uninviteNeedsConfirmation(status: String): Boolean = status == BijouStatus.GOING || status == BijouStatus.MAYBE

    fun uninviteTitle(name: String): String = "Retirer $name du Bijou ?"
    fun uninviteMessage(name: String): String = "$name sera prévenu."
    const val UNINVITE = "Désinviter"

    /** « Non » is not offered to the owner. */
    fun canDecline(b: BijouDto, me: String): Boolean = b.ownerId != me

    /**
     * The « Inviter tous les membres » switch when sharing: on for an organizer, off for a guest who may invite, null
     * (no switch) for a public Bijou or someone who cannot share.
     */
    fun inviteAllDefault(b: BijouDto, me: String, now: Instant = Instant.now()): Boolean? {
        if (b.isPublic || !canInvite(b, me, now)) return null
        return isOrganizer(b, me)
    }

    /** Tab badge: Bijoux I am invited to and have not answered, not cancelled, not over. */
    fun badgeCount(upcoming: List<BijouDto>, now: Instant = Instant.now()): Int =
        upcoming.count { it.status == BijouStatus.INVITED && it.cancelledAt == null && !it.isOver(now) }

    // Calendar

    /** What the 📅 button hands to the calendar app (same fields as the Agenda Bije feed). */
    data class CalendarEvent(
        val title: String,
        val start: Instant,
        val end: Instant,
        val location: String?,
        val notes: String,
        val url: String,
    )

    /** « 💎 title », end (or start + 2 h), place, then the description, a blank line and the Bijou's link on [server]. */
    fun calendarEvent(b: BijouDto, server: String): CalendarEvent {
        val link = "${server.trimEnd('/')}/b/${b.id}"
        val description = b.description?.takeIf { it.isNotBlank() }
        val end = b.endsAt?.takeIf { it.isAfter(b.startsAt) } ?: b.startsAt.plus(DEFAULT_LENGTH)
        return CalendarEvent(
            title = previewOf(b.title), start = b.startsAt, end = end, location = b.location?.takeIf { it.isNotBlank() },
            notes = description?.let { "$it\n\n$link" } ?: link, url = link,
        )
    }

    private fun encode(text: String): String = URLEncoder.encode(text, "UTF-8").replace("+", "%20")

    private val UTC_STAMP: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss'Z'").withZone(ZoneOffset.UTC)

    /** Google Calendar's « add an event » page (the fallback when no calendar app takes the event). */
    fun googleTemplateUrl(e: CalendarEvent): String {
        var query = "action=TEMPLATE&text=${encode(e.title)}&dates=${UTC_STAMP.format(e.start)}/${UTC_STAMP.format(e.end)}"
        e.location?.let { query += "&location=${encode(it)}" }
        query += "&details=${encode(e.notes)}"
        return "https://calendar.google.com/calendar/render?$query"
    }

    /** Google Calendar's « subscribe to a calendar » link for the Agenda Bije (`webcal://` address). */
    fun googleSubscribeUrl(webcal: String): String = "https://calendar.google.com/calendar/r?cid=${encode(webcal)}"

    /** A Google Maps search for a place. */
    fun mapsUrl(location: String): String = "https://www.google.com/maps/search/?api=1&query=${encode(location)}"
}
