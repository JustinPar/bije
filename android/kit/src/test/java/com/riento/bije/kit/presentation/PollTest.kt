package com.riento.bije.kit.presentation

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.PollDto
import com.riento.bije.kit.model.PollOptionDto
import com.riento.bije.kit.model.PollVotedPayload
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.one
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Polls (docs/superpowers/specs/2026-10-17-polls-design.md): shared rules, decoding, and my votes in the store. */
@RunWith(RobolectricTestRunner::class)
class PollTest {
    private fun cases(key: String) =
        Json.parseToJsonElement(
            File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/polls.json").readText(),
        ).jsonObject.getValue(key).jsonArray.map { it.jsonObject }

    /** `QUESTION_n` and `OPTION_n` stand for n times « a ». */
    private fun expand(text: String) = Regex("^(QUESTION|OPTION)_(\\d+)$").find(text)?.let { "a".repeat(it.groupValues[2].toInt()) } ?: text

    @Test
    fun sharedValidationCases() {
        val cases = cases("validation")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val question = expand(case.getValue("question").jsonPrimitive.content)
            val options = case.getValue("options").jsonArray.map { expand(it.jsonPrimitive.content) }
            val kept = PollRules.validate(question, options)
            assertEquals("$question $options", case.getValue("ok").jsonPrimitive.boolean, kept != null)
            case["kept"]?.let { expected -> assertEquals(expected.jsonArray.map { expand(it.jsonPrimitive.content) }, kept) }
        }
    }

    @Test
    fun sharedVotersAndResultsCases() {
        for (case in cases("voters")) {
            assertEquals(case.getValue("label").jsonPrimitive.content, PollRules.votersLabel(case.getValue("count").jsonPrimitive.int))
        }
        for (case in cases("results")) {
            val got = PollRules.results(case.getValue("votes").jsonArray.map { it.jsonPrimitive.int }, case.getValue("closed").jsonPrimitive.boolean)
            assertEquals(case.getValue("winners").jsonArray.map { it.jsonPrimitive.int }, got.winners)
            case.getValue("widths").jsonArray.map { it.jsonPrimitive.double }.forEachIndexed { i, w -> assertEquals(w, got.widths[i], 0.001) }
        }
    }

    @Test
    fun votingClosingAndAdding() {
        assertEquals(listOf("a"), PollRules.toggled(emptyList(), "a", multiple = false))
        assertEquals(listOf("b"), PollRules.toggled(listOf("a"), "b", multiple = false))
        assertEquals(emptyList<String>(), PollRules.toggled(listOf("a"), "a", multiple = false))
        assertEquals(listOf("a", "b"), PollRules.toggled(listOf("a"), "b", multiple = true))
        assertEquals(listOf("b"), PollRules.toggled(listOf("a", "b"), "a", multiple = true))
        val now = Instant.parse("2026-10-17T12:00:00Z")
        val open = PollDto("Où ?", options = listOf(PollOptionDto("a", "Pizza")))
        assertFalse(PollRules.isClosed(open, now))
        assertTrue(PollRules.isClosed(open.copy(closedAt = now), now))
        assertTrue(PollRules.isClosed(open.copy(closesAt = now.minusSeconds(60)), now))
        assertTrue(PollRules.canAdd(" Tacos ", open))
        assertFalse(PollRules.canAdd("pizza", open))
        assertFalse(PollRules.canAdd("  ", open))
        assertNull(PollRules.addProblem(" Tacos ", open))
        assertEquals("Cette réponse existe déjà.", PollRules.addProblem("pizza", open))
        assertEquals("100 caractères au maximum.", PollRules.addProblem("a".repeat(101), open))
    }

    /** My answers put on a poll: totals, voters and people as the server gives them back. */
    @Test
    fun sharedMyVoteCases() {
        val cases = cases("my_vote")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            fun ints(key: String) = case.getValue(key).jsonArray.map { it.jsonPrimitive.int }
            fun voters(key: String) = (case.getValue(key) as? JsonArray)?.map { list -> list.jsonArray.map { it.jsonPrimitive.content } }
            fun ids(key: String) = ints(key).map { "o$it" }
            val poll = PollDto(
                "Où ?", multiple = case.getValue("multiple").jsonPrimitive.boolean, anonymous = voters("voters") == null,
                voterCount = case.getValue("voter_count").jsonPrimitive.int, myVotes = ids("mine"),
                options = ints("votes").mapIndexed { i, votes -> PollOptionDto("o$i", "o$i", votes, voters("voters")?.get(i)) },
            )
            val got = PollRules.applying(ids("wanted"), poll, "me")
            assertEquals(ints("votes_after"), got.options.map { it.votes })
            assertEquals(voters("voters_after") ?: List(got.options.size) { null }, got.options.map { it.voters })
            assertEquals(case.getValue("voter_count_after").jsonPrimitive.int, got.voterCount)
            assertEquals(ids("wanted"), got.myVotes)
        }
    }

    private val openPoll = PollDto(
        "Où ?", multiple = true, anonymous = true, voterCount = 1, myVotes = emptyList(),
        options = listOf("a", "b", "c").map { PollOptionDto(it, it, if (it == "a") 1 else 0, null) },
    )

    /** Two answers ticked before the first request ends: both show, the second goes out after the first. */
    @Test
    fun touchesDuringARequestAreSentAfterIt() {
        var stored = openPoll
        assertEquals(stored, PollVoting().shown(stored, "me"))
        val first = PollVoting().touched("a", stored)
        assertEquals(listOf("a"), first.send)
        val second = first.voting.touched("b", stored)
        assertNull(second.send)
        var voting = second.voting
        assertEquals(listOf(2, 1, 0), voting.shown(stored, "me").options.map { it.votes })
        assertEquals(2, voting.shown(stored, "me").voterCount)
        // The first answer is stored: the second touch stays on screen, counted once.
        stored = PollRules.applying(listOf("a"), stored, "me")
        voting = voting.stored(stored.myVotes)
        assertEquals(listOf(2, 1, 0), voting.shown(stored, "me").options.map { it.votes })
        val next = voting.finished(ok = true)
        assertEquals(listOf("a", "b"), next.send)
        stored = PollRules.applying(listOf("a", "b"), stored, "me")
        val last = next.voting.stored(listOf("b", "a")).finished(ok = true)
        assertNull(last.send)
        assertEquals(PollVoting(), last.voting)
    }

    /** The shared event brings the new totals before my own answers: I am not counted twice. */
    @Test
    fun totalsArrivingFirstDoNotCountMeTwice() {
        val touched = PollVoting().touched("a", openPoll).voting
        val stored = openPoll.copy(voterCount = 2, options = openPoll.options.map { if (it.id == "a") it.copy(votes = 2) else it })
        val shown = touched.stored(stored.myVotes).shown(stored, "me")
        assertEquals(2, shown.options[0].votes)
        assertEquals(2, shown.voterCount)
    }

    @Test
    fun aRefusedVoteShowsTheStoredAnswersAgain() {
        val touched = PollVoting().touched("a", openPoll).voting.touched("b", openPoll).voting
        val refused = touched.finished(ok = false)
        assertNull(refused.send)
        assertEquals(openPoll, refused.voting.shown(openPoll, "me"))
    }

    /** The creation form: an empty field is always there for the next answer, up to ten. */
    @Test
    fun draftGrowsAsItIsTyped() {
        var draft = PollDraft.of()
        assertEquals(listOf("", ""), draft.options)
        val (first, second) = draft.answers.map { it.id }
        assertFalse(draft.canRemove(first))
        assertTrue(draft.isLast(second))
        draft = draft.edited(first, "Pizza").edited(second, "Sushis")
        assertEquals(listOf("Pizza", "Sushis", ""), draft.options)
        assertFalse(draft.canRemove(draft.answers[2].id))
        draft = draft.edited(second, "")
        assertEquals(listOf("Pizza", ""), draft.options)
        assertEquals("the field being emptied keeps the focus", second, draft.answers[1].id)
        draft = draft.edited(second, "pizza ")
        assertTrue(draft.hasDuplicates)
        draft = draft.removed(first)
        assertEquals(listOf("pizza ", ""), draft.options)
        assertFalse(draft.hasDuplicates)
        assertEquals(draft.answers.size, draft.answers.map { it.id }.toSet().size)
        assertEquals(100, draft.edited(second, "é".repeat(101)).options[0].length)
        assertEquals("a b", draft.edited(second, "a\nb").options[0])
        val full = PollDraft.of((1..10).map { "$it" })
        assertEquals(10, full.answers.size)
        assertTrue(full.isFull)
    }

    @Test
    fun returnInTheQuestionMovesOn() {
        assertEquals(PollRules.Typed("Où ?", true), PollRules.typedQuestion("Où ?\n", "Où ?"))
        assertEquals(PollRules.Typed("Où ?", true), PollRules.typedQuestion("Où\n ?", "Où ?"))
        // Return also accepts the keyboard's correction, or comes with the last keys typed: one change.
        assertEquals(PollRules.Typed("On part", true), PollRules.typedQuestion("On part\n", "On prat"))
        assertEquals(PollRules.Typed("On part", true), PollRules.typedQuestion("On part\n", "On p"))
        assertEquals(PollRules.Typed("Où ? Quand ?", false), PollRules.typedQuestion("Où ?\nQuand ?", ""))
        assertEquals(PollRules.Typed("Où ?", false), PollRules.typedQuestion("Où ?", "Où "))
        assertEquals(300, PollRules.typedQuestion("a".repeat(301), "").text.length)
        // Cut between characters, not inside one: « 🍕 » is two chars, one code point.
        assertEquals("🍕".repeat(100), PollRules.typedOption("🍕".repeat(101)))
    }

    @Test
    fun datesAndPreview() {
        val zone = ZoneId.of("Europe/Paris")
        fun at(day: Int, hour: Int, minute: Int) = ZonedDateTime.of(2026, 10, day, hour, minute, 0, 0, zone).toInstant()
        val now = at(17, 10, 0)
        assertEquals("Se termine aujourd’hui à 21 h", PollRules.closesLabel(at(17, 21, 0), now, zone))
        assertEquals("Se termine demain à 9 h 30", PollRules.closesLabel(at(18, 9, 30), now, zone))
        assertEquals("Se termine le 24/10 à 21 h", PollRules.closesLabel(at(24, 21, 0), now, zone))
        assertEquals(listOf("Jamais", "Dans 1 heure", "Ce soir", "Demain", "Dans une semaine"), PollRules.closePresets(now, zone).map { it.label })
        assertFalse(PollRules.closePresets(at(17, 20, 30), zone).map { it.label }.contains("Ce soir"))
        assertTrue(PollRules.closeDateIsValid(now.plusSeconds(300), now))
        assertFalse(PollRules.closeDateIsValid(now.plusSeconds(120), now))
        assertEquals("📊 Où dîner ?", Queries.previewText("poll", "📊 Sondage : Où dîner ?\n• Pizza\n(Mets Bije à jour pour voter.)", false))
    }

    @Test
    fun fixturesDecode() {
        val poll = Fixture.decode<MessageDto>("poll_message").poll!!
        assertEquals(listOf("Pizza", "Sushis", "Tacos"), poll.options.map { it.text })
        assertEquals(listOf(poll.options[0].id), poll.myVotes)
        assertNotNull(poll.closesAt)
        assertNotNull(poll.options[2].addedBy)
        val secret = Fixture.decode<MessageDto>("poll_message_anonymous").poll!!
        assertTrue(secret.options.all { it.voters == null })
        assertNotNull(secret.closedAt)
        assertNull(Fixture.decode<MessageDto>("message").poll)
    }

    /** Shared events carry no `my_votes`: the stored ones stay; `poll.voted` (private) replaces them. */
    @Test
    fun storeKeepsMyVotes() {
        val store = Store.inMemory()
        val message = Make.message("p1", "g", seq = 1, kind = "poll").copy(
            poll = PollDto("Où ?", anonymous = true, voterCount = 1, options = listOf(PollOptionDto("o1", "Pizza", 1, null)), myVotes = listOf("o1")),
        )
        store.applySnapshot(Make.snapshot(messages = listOf(message)), cursor = 10)
        val shared = message.copy(poll = message.poll!!.copy(myVotes = null, voterCount = 2))
        store.applyEvents(listOf(Make.event(11, EventPayload.MessageUpdated(shared), "g")), 11, me = Make.ME)
        fun stored() = store.db.read { it.one("SELECT * FROM messages WHERE id = 'p1'", map = MessageRecord::from) }!!.poll!!
        assertEquals(2, stored().voterCount)
        assertEquals(listOf("o1"), stored().myVotes)
        store.applyEvents(listOf(Make.event(12, EventPayload.PollVoted(PollVotedPayload("p1", emptyList())), null)), 12, me = Make.ME)
        assertEquals(emptyList<String>(), stored().myVotes)
    }
}
