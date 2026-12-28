package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.PollDto
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/**
 * Polls (docs/superpowers/specs/2026-10-17-polls-design.md): the rules every client shares
 * (`contract/cases/polls.json`) and the texts of the card. Port of BijeKit `Poll.swift`.
 */
object PollRules {
    const val MAX_QUESTION_CHARS = 300
    const val MAX_OPTION_CHARS = 100
    const val MAX_OPTIONS = 10
    const val MAX_TOTAL_OPTIONS = 20

    /** Case and repeated spaces ignored: « Pizza  au feu » is « pizza au FEU ». */
    internal fun fold(text: String) = text.trim().split(Regex("\\s+")).joinToString(" ").lowercase()

    private fun length(text: String) = text.codePointCount(0, text.length)

    /** The answers kept (trimmed, empty ones dropped) when the poll can be sent, else null. */
    fun validate(question: String, options: List<String>): List<String>? {
        val q = question.trim()
        if (q.isEmpty() || length(q) > MAX_QUESTION_CHARS) return null
        val kept = options.map { it.trim() }.filter { it.isNotEmpty() }
        if (kept.size !in 2..MAX_OPTIONS || kept.any { length(it) > MAX_OPTION_CHARS }) return null
        if (kept.map(::fold).toSet().size != kept.size) return null
        return kept
    }

    /** An answer a member may add: not empty, not too long, not already there. */
    fun canAdd(text: String, poll: PollDto): Boolean = text.isNotBlank() && addProblem(text, poll) == null

    /** Why a typed answer cannot be added; null when it can, or while nothing is typed. */
    fun addProblem(text: String, poll: PollDto): String? = when {
        poll.options.size >= MAX_TOTAL_OPTIONS -> "$MAX_TOTAL_OPTIONS réponses au maximum."
        length(text.trim()) > MAX_OPTION_CHARS -> "$MAX_OPTION_CHARS caractères au maximum."
        poll.options.any { fold(it.text) == fold(text) } -> "Cette réponse existe déjà."
        else -> null
    }

    /** « Aucun votant », « 1 votant », « 12 votants » (people, not votes). */
    fun votersLabel(count: Int) = when (count) {
        0 -> "Aucun votant"
        1 -> "1 votant"
        else -> "$count votants"
    }

    /** Closed by someone, or past its date (the server closes it within a minute). */
    fun isClosed(poll: PollDto, now: Instant = Instant.now()) = poll.closedAt != null || poll.closesAt?.let { !it.isAfter(now) } == true

    data class Results(val winners: List<Int>, val widths: List<Double>)

    /** The winners (indices, only once closed and with votes) and each bar's width (votes / the highest count). */
    fun results(votes: List<Int>, closed: Boolean): Results {
        val best = votes.maxOrNull() ?: 0
        val winners = if (closed && best > 0) votes.indices.filter { votes[it] == best } else emptyList()
        return Results(winners, votes.map { if (best == 0) 0.0 else it.toDouble() / best })
    }

    /** My answers after touching [optionId]: moves (single) or toggles (multiple); touching my single answer takes it back. */
    fun toggled(mine: List<String>, optionId: String, multiple: Boolean): List<String> = when {
        multiple -> if (optionId in mine) mine - optionId else mine + optionId
        mine == listOf(optionId) -> emptyList()
        else -> listOf(optionId)
    }

    /**
     * [poll] with my answers replaced by [mine]: its totals and voters as the server will give them, so a touch shows
     * at once (`my_vote` of the shared cases).
     */
    fun applying(mine: List<String>, poll: PollDto, me: String): PollDto {
        val before = poll.myVotes.orEmpty().toSet()
        val after = mine.toSet()
        return poll.copy(
            options = poll.options.map { option ->
                when {
                    option.id in after && option.id !in before -> option.copy(votes = option.votes + 1, voters = option.voters?.plus(me))
                    option.id in before && option.id !in after ->
                        option.copy(votes = maxOf(0, option.votes - 1), voters = option.voters?.filter { it != me })
                    else -> option
                }
            },
            voterCount = when {
                before.isEmpty() && after.isNotEmpty() -> poll.voterCount + 1
                before.isNotEmpty() && after.isEmpty() -> maxOf(0, poll.voterCount - 1)
                else -> poll.voterCount
            },
            myVotes = mine,
        )
    }

    /** « Aucun vote », « 1 vote », « 5 votes » (one answer's). */
    fun votesLabel(count: Int) = when (count) {
        0 -> "Aucun vote"
        1 -> "1 vote"
        else -> "$count votes"
    }

    /** [text] cut to [max] code points, never inside a surrogate pair. */
    internal fun limited(text: String, max: Int): String =
        if (length(text) <= max) text else text.substring(0, text.offsetByCodePoints(0, max))

    /** An added answer as typed: one line, cut to its length. */
    fun typedOption(text: String): String = limited(text.replace(LINE_BREAKS, " "), MAX_OPTION_CHARS)

    /**
     * The question field after a change from [old] to [text]: Return (a tall field takes it as a line break) means
     * « on to the answers » (`done`), alone anywhere or at the end of what changed: it also accepts the keyboard's
     * correction, in one change. Other line breaks, pasted, become spaces.
     */
    fun typedQuestion(text: String, old: String): Typed {
        if (!text.contains(LINE_BREAKS)) return Typed(limited(text, MAX_QUESTION_CHARS), false)
        if (text.length == old.length + 1 && text.replace(LINE_BREAKS, "") == old) return Typed(old, true)
        val joined = text.split(LINE_BREAKS).filter { it.isNotEmpty() }.joinToString(" ")
        return Typed(limited(joined, MAX_QUESTION_CHARS), LINE_BREAKS.matches(text.takeLast(1)))
    }

    data class Typed(val text: String, val done: Boolean)

    private val LINE_BREAKS = Regex("[\\r\\n\u2028\u2029]+")

    /** « Se termine aujourd'hui à 21 h », « … demain à 9 h 30 », « … le 24/10 à 21 h » (in [zone]). */
    fun closesLabel(at: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val date = at.atZone(zone)
        val days = ChronoUnit.DAYS.between(now.atZone(zone).toLocalDate(), date.toLocalDate())
        val day = when (days) {
            0L -> "aujourd’hui"
            1L -> "demain"
            else -> "le %02d/%02d".format(date.dayOfMonth, date.monthValue)
        }
        val hour = if (date.minute == 0) "${date.hour} h" else "${date.hour} h %02d".format(date.minute)
        return "Se termine $day à $hour"
    }

    /** One closing choice of the composer; [at] null: never closes. */
    data class ClosePreset(val label: String, val at: Instant?)

    /** The closing choices of the composer; « Ce soir » only before 20 h. */
    fun closePresets(now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): List<ClosePreset> {
        val local = now.atZone(zone)
        return buildList {
            add(ClosePreset("Jamais", null))
            add(ClosePreset("Dans 1 heure", now.plus(Duration.ofHours(1))))
            if (local.hour < 20) add(ClosePreset("Ce soir", local.withHour(21).withMinute(0).withSecond(0).withNano(0).toInstant()))
            add(ClosePreset("Demain", local.plusDays(1).toInstant()))
            add(ClosePreset("Dans une semaine", local.plusDays(7).toInstant()))
        }
    }

    /** A chosen date the server accepts: 5 minutes to 90 days ahead. */
    fun closeDateIsValid(at: Instant, now: Instant = Instant.now()): Boolean {
        val ahead = Duration.between(now, at)
        return ahead >= Duration.ofMinutes(5) && ahead <= Duration.ofDays(90)
    }

    /** « 📊 Où dîner ? »: the list line and the quoted reply (the fallback body starts with « 📊 Sondage : <question> »). */
    fun preview(body: String): String = "📊 " + question(null, body)

    /** The question of a poll message; without its `poll` object (an older server), from the fallback body. */
    fun question(poll: PollDto?, body: String): String =
        poll?.question ?: body.substringBefore('\n').removePrefix("📊 Sondage : ")
}

/**
 * My touches on a poll's card until the server's answer is stored: shown at once, sent one request at a time (each
 * replaces all my answers), the last touch winning. So several answers can be ticked in a row on a slow network.
 */
data class PollVoting(
    /** My answers as last touched, until the store holds them. */
    private val wanted: List<String>? = null,
    /** The answers of the request on its way. */
    private val inFlight: List<String>? = null,
    /**
     * The poll at my first touch: my answers apply to it, so totals that arrive before my own answers (the shared
     * event comes on its own) do not count me twice.
     */
    private val base: PollDto? = null,
) {
    /** The next state, and the answers to send now (null: nothing). */
    data class Step(val voting: PollVoting, val send: List<String>?)

    /** What the card shows. */
    fun shown(stored: PollDto, me: String): PollDto =
        if (wanted == null || base == null) stored else PollRules.applying(wanted, base, me)

    /** An answer touched. Nothing to send while a request is on its way: [finished] gives the next one. */
    fun touched(optionId: String, stored: PollDto): Step {
        val votes = PollRules.toggled(wanted ?: stored.myVotes.orEmpty(), optionId, stored.multiple)
        val next = copy(wanted = votes, base = if (wanted == null) stored else base)
        return if (inFlight != null) Step(next, null) else Step(next.copy(inFlight = votes), votes)
    }

    /** The request ended: what to send next when I touched more meanwhile. Refused: the stored answers show again. */
    fun finished(ok: Boolean): Step {
        if (!ok) return Step(PollVoting(), null)
        if (wanted == null || wanted.toSet() == inFlight.orEmpty().toSet()) return Step(copy(inFlight = null), null)
        return Step(copy(inFlight = wanted), wanted)
    }

    /** The stored poll changed: it takes over once it holds my last touch, or when nothing is on its way. */
    fun stored(votes: List<String>?): PollVoting = when {
        wanted == null -> this
        inFlight == null || votes.orEmpty().toSet() == wanted.toSet() -> copy(wanted = null, base = null)
        else -> this
    }
}

/**
 * The answers of the creation form: there is always an empty field to type the next one (10 at most), so nothing has
 * to be added by hand, and the empty ones are not sent.
 */
class PollDraft private constructor(val answers: List<Answer>, private val nextId: Int) {
    /** [id]: stable while the answers around it come and go. */
    data class Answer(val id: Int, val text: String)

    val options: List<String> get() = answers.map { it.text }

    /** [text] typed in [id]: cut to its length, the next field opened. */
    fun edited(id: Int, text: String): PollDraft =
        tidy(answers.map { if (it.id == id) it.copy(text = PollRules.typedOption(text)) else it }, nextId)

    /** Not the last empty field, which would come back at once. */
    fun canRemove(id: Int): Boolean {
        val index = answers.indexOfFirst { it.id == id }
        return answers.size > 2 && index >= 0 && (index < answers.lastIndex || answers[index].text.isNotBlank())
    }

    fun removed(id: Int): PollDraft = if (canRemove(id)) tidy(answers.filter { it.id != id }, nextId) else this

    /** The last field: « Terminé » on the keyboard, « Suivant » on the others. */
    fun isLast(id: Int): Boolean = answers.last().id == id

    /** Two answers are the same (case and spaces ignored): why « Envoyer » stays grey. */
    val hasDuplicates: Boolean
        get() = options.filter { it.isNotBlank() }.map(PollRules::fold).let { it.toSet().size != it.size }

    val isFull: Boolean get() = answers.size == PollRules.MAX_OPTIONS && answers.last().text.isNotBlank()

    companion object {
        fun of(texts: List<String> = emptyList()): PollDraft =
            tidy(texts.mapIndexed { index, text -> Answer(index, PollRules.typedOption(text)) }, texts.size)

        /** Two fields at least, one empty field at the end, no more. */
        private fun tidy(answers: List<Answer>, nextId: Int): PollDraft {
            val kept = answers.toMutableList()
            var id = nextId
            while (kept.size > 2 && kept[kept.lastIndex].text.isBlank() && kept[kept.lastIndex - 1].text.isBlank()) kept.removeAt(kept.lastIndex)
            while (kept.size < 2) kept += Answer(id++, "")
            if (kept.size < PollRules.MAX_OPTIONS && kept.last().text.isNotBlank()) kept += Answer(id++, "")
            return PollDraft(kept, id)
        }
    }
}
