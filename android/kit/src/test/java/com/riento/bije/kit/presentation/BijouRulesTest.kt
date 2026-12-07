package com.riento.bije.kit.presentation

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.BijouCounts
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouResponseDto
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.model.Visibility
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.net.URLDecoder
import java.time.Duration
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId

/** The shared cases of `contract/cases/bijoux.json`, one test per key (BijeKit `BijouRulesTests`), plus local rules. */
class BijouRulesTest {
    private val cases: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("bije.contractFixtures"), "../cases/bijoux.json").readText()).jsonObject

    /** The `*_local` times of the cases are naive device times: the tests run them in Paris, set here explicitly. */
    private val paris: ZoneId = ZoneId.of("Europe/Paris")

    private fun rows(key: String) = cases.getValue(key).jsonArray.map { it.jsonObject }
    private fun JsonObject.text(key: String): String? = this[key]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun JsonObject.instant(key: String): Instant? = text(key)?.let(Instant::parse)
    private fun JsonObject.local(key: String): Instant? = text(key)?.let { LocalDateTime.parse(it).atZone(paris).toInstant() }
    private fun JsonObject.strings(key: String): List<String> = getValue(key).jsonArray.map { it.jsonPrimitive.content }

    /** `TITLE_81` and the like: n times « a ». */
    private fun expand(text: String?): String {
        val token = Regex("^(TITLE|LOCATION|DESCRIPTION)_(\\d+)$").matchEntire(text ?: return "") ?: return text
        return "a".repeat(token.groupValues[2].toInt())
    }

    private fun validate(c: JsonObject) = BijouRules.validate(
        expand(c.text("title")), c.instant("starts_at"), c.instant("ends_at"), expand(c.text("location")), expand(c.text("description")),
        originalStartsAt = c.instant("original_starts_at"), now = c.instant("now")!!,
    ).map { it.code }

    @Test
    fun validationCases() {
        for (c in rows("validation")) assertEquals(c.toString(), c.strings("errors"), validate(c))
    }

    @Test
    fun validationEditCases() {
        for (c in rows("validation_edit")) assertEquals(c.toString(), c.strings("errors"), validate(c))
    }

    @Test
    fun validationMessages() {
        val messages = cases.getValue("validation_messages").jsonObject
        assertEquals(BijouRules.FormError.entries.size, messages.size)
        for (error in BijouRules.FormError.entries) assertEquals(error.code, messages.getValue(error.code).jsonPrimitive.content, error.message)
    }

    /** No shared case (the server needs a start): a form without one is blamed first for the start. */
    @Test
    fun aMissingStart() {
        val now = Instant.parse("2026-10-20T10:00:00Z")
        assertEquals(listOf(BijouRules.FormError.StartMissing), BijouRules.validate("A", null, null, "", "", now = now))
        assertEquals(listOf(BijouRules.FormError.TitleEmpty, BijouRules.FormError.StartMissing), BijouRules.validate(" ", null, now, "", "", now = now))
    }

    @Test
    fun pastCases() {
        for (c in rows("past")) {
            assertEquals(c.toString(), c.getValue("past").jsonPrimitive.boolean, BijouRules.isPast(c.instant("starts_at")!!, c.instant("ends_at"), c.instant("now")!!))
        }
    }

    @Test
    fun rowLabelCases() {
        for (c in rows("row_label")) {
            assertEquals(c.toString(), c.text("label"), BijouRules.rowLabel(c.local("starts_local")!!, c.getValue("going").jsonPrimitive.int, c.local("now_local")!!, paris))
        }
    }

    @Test
    fun dateBadgeCases() {
        for (c in rows("date_badge")) assertEquals(c.toString(), c.text("badge"), BijouRules.pill(c.local("starts_local")!!, paris).label)
    }

    @Test
    fun detailLabelCases() {
        for (c in rows("detail_label")) {
            assertEquals(c.toString(), c.text("label"), BijouRules.dateLine(c.local("starts_local")!!, c.local("ends_local"), c.local("now_local")!!, paris))
        }
    }

    @Test
    fun sectionCases() {
        for (c in rows("section")) assertEquals(c.toString(), c.text("section"), BijouRules.section(c.local("starts_local")!!, c.local("now_local")!!, paris))
    }

    @Test
    fun goingCases() {
        for (c in rows("going")) assertEquals(c.text("label"), BijouRules.goingLabel(c.getValue("count").jsonPrimitive.int))
    }

    @Test
    fun namesCases() {
        for (c in rows("names")) {
            val verb = if (c.text("verb") == "keen") BijouRules.NamesVerb.IsKeen else BijouRules.NamesVerb.Participate
            assertEquals(c.text("label"), BijouRules.names(c.strings("names"), c.getValue("total").jsonPrimitive.int, verb))
        }
    }

    /** Beyond three people, two names and « n autres », even with three names at hand (a card's preview). */
    @Test
    fun namesBeyondThreeKeepTwo() {
        assertEquals("Justin, Gabou et 6 autres participent", BijouRules.names(listOf("Justin", "Gabou", "Rom1"), 8, BijouRules.NamesVerb.Participate))
        assertEquals("Justin, Gabou et 2 autres sont chauds", BijouRules.names(listOf("Justin", "Gabou", "Rom1"), 4, BijouRules.NamesVerb.IsKeen))
        assertEquals("Justin, Gabou et Rom1 participent", BijouRules.names(listOf("Justin", "Gabou", "Rom1"), 3, BijouRules.NamesVerb.Participate))
    }

    @Test
    fun tagCases() {
        for (c in rows("tag")) {
            assertEquals(
                c.toString(), c.text("tag"),
                BijouRules.tag(c.text("my_status"), c.getValue("cancelled").jsonPrimitive.boolean, c.getValue("past").jsonPrimitive.boolean),
            )
        }
    }

    /** « Non » shows like « Peut-être » (#245): past or not, in grey; « Annulé » still wins. */
    @Test
    fun declinedTagIsNonInGrey() {
        assertEquals("Non", BijouRules.tag(BijouStatus.DECLINED, cancelled = false, past = false))
        assertEquals("Non", BijouRules.tag(BijouStatus.DECLINED, cancelled = false, past = true))
        assertEquals("Annulé", BijouRules.tag(BijouStatus.DECLINED, cancelled = true, past = false))
        assertEquals(BijouRules.TagTone.Neutral, BijouRules.TagTone.of(BijouStatus.DECLINED, cancelled = false))
    }

    @Test
    fun countsLineCases() {
        for (c in rows("counts_line")) {
            fun n(k: String) = c.getValue(k).jsonPrimitive.int
            assertEquals(c.text("label"), BijouRules.countsLine(BijouCounts(n("going"), n("maybe"), n("invited"))))
        }
    }

    @Test
    fun organizersLineCases() {
        for (c in rows("organizers_line")) assertEquals(c.text("label"), BijouRules.organizersLine(c.strings("names"), c.text("visibility")!!))
    }

    @Test
    fun responseButtonCases() {
        for (c in rows("response_button")) assertEquals(c.text("label"), BijouRules.responseButton(c.text("my_status")))
    }

    @Test
    fun cardHeaderCases() {
        for (c in rows("card_header")) {
            assertEquals(c.text("label"), BijouRules.cardHeader(c.text("header"), c.text("author")!!, c.getValue("mine").jsonPrimitive.boolean))
        }
    }

    @Test
    fun previewCases() {
        for (c in rows("preview")) assertEquals(c.text("label"), BijouRules.previewOf(c.text("title")!!))
        assertEquals("💎 Les 30 ans de Rob", BijouRules.preview("💎 Bijou : Les 30 ans de Rob\nSamedi 24 octobre à 21 h\n(Mets Bije à jour pour répondre.)"))
    }

    /** A UTC instant reads in the device's zone: Saturday 24 October 19:00 UTC is 21 h in Paris, 15 h in New York. */
    @Test
    fun anInstantReadsInTheDeviceZone() {
        val start = Instant.parse("2026-10-24T19:00:00Z")
        val now = Instant.parse("2026-10-20T10:00:00Z")
        assertEquals("Samedi, 21 h", BijouRules.whenLine(start, now, paris))
        assertEquals("Samedi, 15 h", BijouRules.whenLine(start, now, ZoneId.of("America/New_York")))
        assertEquals(BijouRules.Pill("DIM", "25"), BijouRules.pill(start, ZoneId.of("Asia/Tokyo")))
        // The DST night (25 October 2026): 21 h to 2 h is still « – 2 h », the pill stays on Saturday.
        assertEquals("Samedi 24 octobre, 21 h – 2 h", BijouRules.dateLine(start, Instant.parse("2026-10-25T01:00:00Z"), now, paris))
        assertEquals("SAM 24", BijouRules.pill(start, paris).label)
    }

    private val owner = "tony"
    private val base: BijouDto = BijeJson.decodeFromString(BijouDto.serializer(), Fixture.text("bijou"))
        .copy(ownerId = owner, organizerIds = listOf(owner, "rob"), visibility = Visibility.PRIVATE, guestsCanInvite = false, myStatus = BijouStatus.INVITED)
    private val now = Instant.parse("2026-10-20T10:00:00Z")

    @Test
    fun rights() {
        assertFalse("a guest of a private Bijou", BijouRules.canInvite(base, "zoe", now))
        assertTrue("an organizer", BijouRules.canInvite(base, "rob", now))
        assertTrue("guests may invite", BijouRules.canInvite(base.copy(guestsCanInvite = true), "zoe", now))
        assertFalse("not after « Non »", BijouRules.canInvite(base.copy(guestsCanInvite = true, myStatus = BijouStatus.DECLINED), "zoe", now))
        assertTrue("anyone, for a public one", BijouRules.canInvite(base.copy(visibility = Visibility.PUBLIC, myStatus = null), "zoe", now))
        assertFalse("never once cancelled", BijouRules.canShare(base.copy(cancelledAt = now), "rob", now))
        assertFalse(BijouRules.canDecline(base, owner))
        assertTrue(BijouRules.canDecline(base, "rob"))
        assertEquals(listOf(BijouStatus.GOING, BijouStatus.MAYBE), BijouRules.responseChoices(base, owner))
        assertTrue(BijouRules.declineNeedsConfirmation(base, "rob"))
        assertFalse(BijouRules.declineNeedsConfirmation(base, owner))
        assertFalse(BijouRules.canRespond(base.copy(cancelledAt = now), now))
        assertFalse("over", BijouRules.canRespond(base, base.startsAt.plusSeconds(23 * 3600)))
        assertTrue(BijouRules.canRespond(base, now))
        assertNull("public: no switch", BijouRules.inviteAllDefault(base.copy(visibility = Visibility.PUBLIC), "rob", now))
        assertEquals(true, BijouRules.inviteAllDefault(base, "rob", now))
        assertEquals(false, BijouRules.inviteAllDefault(base.copy(guestsCanInvite = true), "zoe", now))
        assertNull("cannot share", BijouRules.inviteAllDefault(base, "zoe", now))
        assertTrue(BijouRules.canManage(base, "rob", now))
        assertFalse(BijouRules.canManage(base, "zoe", now))
        assertTrue(BijouRules.canOpenDiscussion(BijouStatus.MAYBE))
        assertFalse(BijouRules.canOpenDiscussion(BijouStatus.INVITED))
    }

    @Test
    fun uninviting() {
        assertTrue("an organizer, someone else", BijouRules.canUninvite(base, "rob", "zoe", now))
        assertTrue("the owner too", BijouRules.canUninvite(base, owner, "rob", now))
        assertFalse("never the owner", BijouRules.canUninvite(base, "rob", owner, now))
        assertFalse("never myself", BijouRules.canUninvite(base, "rob", "rob", now))
        assertFalse("not a guest", BijouRules.canUninvite(base, "zoe", "max", now))
        assertFalse("not once cancelled", BijouRules.canUninvite(base.copy(cancelledAt = now), "rob", "zoe", now))
        assertFalse("not once over", BijouRules.canUninvite(base, "rob", "zoe", base.startsAt.plusSeconds(23 * 3600)))
        val declined = listOf(BijouResponseDto("zoe", BijouStatus.DECLINED))
        assertTrue("a private « Non »", BijouRules.canUninvite(base.copy(responses = declined), "rob", "zoe", now))
        assertFalse("not a public « Non »", BijouRules.canUninvite(base.copy(visibility = Visibility.PUBLIC, responses = declined), "rob", "zoe", now))
        assertTrue(BijouRules.uninviteNeedsConfirmation(BijouStatus.GOING))
        assertTrue(BijouRules.uninviteNeedsConfirmation(BijouStatus.MAYBE))
        assertFalse(BijouRules.uninviteNeedsConfirmation(BijouStatus.INVITED))
        assertFalse(BijouRules.uninviteNeedsConfirmation(BijouStatus.DECLINED))
        assertEquals("Retirer Gabou du Bijou ?", BijouRules.uninviteTitle("Gabou"))
        assertEquals("Gabou sera prévenu.", BijouRules.uninviteMessage("Gabou"))
    }

    @Test
    fun badgeCount() {
        val list = listOf(
            base.copy(id = "a"),
            base.copy(id = "b", cancelledAt = now),
            base.copy(id = "c", myStatus = BijouStatus.GOING),
            base.copy(id = "d", startsAt = now.minus(Duration.ofHours(7)), endsAt = null),
        )
        assertEquals(1, BijouRules.badgeCount(list, now))
    }

    @Test
    fun calendarEventDefaultsToTwoHoursAndEndsWithTheLink() {
        val e = BijouRules.calendarEvent(base.copy(endsAt = null), "https://bije.pariente.org/")
        assertEquals("💎 Les 30 ans de Rob", e.title)
        assertEquals(base.startsAt.plusSeconds(7200), e.end)
        assertEquals("Le Perchoir", e.location)
        assertEquals("Apportez un gâteau.\n\nhttps://bije.pariente.org/b/${base.id}", e.notes)
        assertEquals("https://bije.pariente.org/b/${base.id}", BijouRules.calendarEvent(base.copy(description = " "), "https://bije.pariente.org").notes)
        // The event's link opens the app.
        assertEquals(AppLink.Bijou(base.id), AppLink.parse(e.notes.substringAfterLast("\n"), "https://bije.pariente.org/"))
    }

    @Test
    fun googleAndMapsUrls() {
        val e = BijouRules.calendarEvent(base.copy(startsAt = Instant.parse("2026-10-24T19:00:00Z"), endsAt = null), "https://bije.pariente.org")
        val template = BijouRules.googleTemplateUrl(e)
        assertTrue(template.startsWith("https://calendar.google.com/calendar/render?action=TEMPLATE&text="))
        assertTrue(template.contains("&dates=20261024T190000Z/20261024T210000Z"))
        val webcal = "webcal://bije.pariente.org/agenda/abc.ics"
        val subscribe = BijouRules.googleSubscribeUrl(webcal)
        assertEquals(webcal, URLDecoder.decode(subscribe.substringAfter("cid="), "UTF-8"))
        assertEquals("https://www.google.com/maps/search/?api=1&query=Le%20Perchoir%2C%20Paris", BijouRules.mapsUrl("Le Perchoir, Paris"))
    }

    @Test
    fun peopleSectionsAndFaces() {
        val responses = listOf("a" to BijouStatus.GOING, "b" to BijouStatus.DECLINED, "c" to BijouStatus.GOING, "d" to BijouStatus.INVITED, "e" to BijouStatus.GOING, "f" to BijouStatus.GOING)
            .map { com.riento.bije.kit.model.BijouResponseDto(it.first, it.second) }
        assertEquals(listOf("Je participe", "Sans réponse", "Non"), BijouRules.peopleSections(responses).map { it.title })
        assertEquals(listOf("a", "c", "e"), BijouRules.goingFaces(base.copy(responses = responses)))
    }

    @Test
    fun listSectionsAndDefaultStart() {
        val start = LocalDateTime.parse("2026-10-20T18:40").atZone(paris).toInstant()
        assertEquals(LocalDateTime.parse("2026-10-20T20:00").atZone(paris).toInstant(), BijouRules.defaultStart(start, paris))
        val sections = BijouRules.listSections(
            listOf(base.copy(id = "a", startsAt = start), base.copy(id = "b", startsAt = start.plusSeconds(86400)), base.copy(id = "c", startsAt = start.plus(Duration.ofDays(30)))),
            now = start, zone = paris,
        )
        assertEquals(listOf("Aujourd'hui", "Cette semaine", "Novembre"), sections.map { it.title })
    }

    @Test
    fun aBijouDiscussionHasTheCalendarKind() {
        assertEquals(ConversationKind.Bijou, ConversationKind.of("group", "private", "b1"))
        assertEquals(ConversationKind.Bijou, ConversationKind.of("group", "public", "b1"))
        assertEquals(ConversationKind.PrivateGroup, ConversationKind.of("group", "private"))
        assertTrue(ConversationKind.Bijou.hasIcon)
        assertFalse(ConversationKind.PublicGroup.hasIcon)
    }
}
