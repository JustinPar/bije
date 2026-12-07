package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessagePreview
import com.riento.bije.kit.store.ReadReceipt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant
import java.time.ZoneId

class PresentationTest {
    private val paris = ZoneId.of("Europe/Paris")

    private fun date(text: String): Instant = Instant.parse(text)

    @Test
    fun timesAndDays() {
        val now = date("2026-09-30T12:00:00Z") // Wednesday 14:00 in Paris
        assertEquals("14:05", DateLabels.time(date("2026-09-30T12:05:00Z"), paris))
        assertEquals("14 h 05", DateLabels.spokenTime(date("2026-09-30T12:05:00Z"), paris))
        assertEquals("Aujourd'hui", DateLabels.day(date("2026-09-30T06:00:00Z"), now, paris))
        assertEquals("Hier", DateLabels.day(date("2026-09-29T06:00:00Z"), now, paris))
        assertEquals("Lundi 28 septembre", DateLabels.day(date("2026-09-28T06:00:00Z"), now, paris))
        assertEquals("Mercredi 24 décembre 2025", DateLabels.day(date("2025-12-24T06:00:00Z"), now, paris))
        assertEquals("10:00", DateLabels.listTimestamp(date("2026-09-30T08:00:00Z"), now, paris))
        assertEquals("Hier", DateLabels.listTimestamp(date("2026-09-29T08:00:00Z"), now, paris))
        assertEquals("samedi", DateLabels.listTimestamp(date("2026-09-26T08:00:00Z"), now, paris))
        assertEquals("01/09/2026", DateLabels.listTimestamp(date("2026-09-01T08:00:00Z"), now, paris))
    }

    /** F6: the mute end shows its time once (it used to read « Jusqu'à 22:05 22:05 » the same day). */
    @Test
    fun mutedUntilShowsTheTimeOnce() {
        val now = date("2026-09-30T12:00:00Z") // Wednesday 14:00 in Paris
        assertEquals("Jusqu'à 22:05", DateLabels.mutedUntil(date("2026-09-30T20:05:00Z"), now, paris))
        assertEquals("Jusqu'à demain, 06:05", DateLabels.mutedUntil(date("2026-10-01T04:05:00Z"), now, paris))
        assertEquals("Jusqu'au 7 octobre, 14:00", DateLabels.mutedUntil(date("2026-10-07T12:00:00Z"), now, paris))
        assertEquals("Jusqu'au 2 janvier 2027, 13:00", DateLabels.mutedUntil(date("2027-01-02T12:00:00Z"), now, paris))
    }

    @Test
    fun memberCountIsSingularForZeroAndOne() {
        assertEquals("0 membre", MessageText.memberCount(0))
        assertEquals("1 membre", MessageText.memberCount(1))
        assertEquals("4 membres", MessageText.memberCount(4))
    }

    /** #15: `#` before a public group, a lock before a private one, nothing before a direct message. */
    @Test
    fun conversationKindFromKindAndVisibility() {
        assertEquals(ConversationKind.PublicGroup, ConversationKind.of("group", "public"))
        assertEquals(ConversationKind.PrivateGroup, ConversationKind.of("group", "private"))
        assertEquals("an unknown visibility is private", ConversationKind.PrivateGroup, ConversationKind.of("group", "secret"))
        assertEquals("a direct message is never public", ConversationKind.Direct, ConversationKind.of("direct", "public"))
        assertEquals(listOf("message direct", "groupe privé", "groupe public", "discussion d'un Bijou"), ConversationKind.entries.map { it.spoken })
        assertEquals(listOf("Message direct", "Groupe privé", "Groupe public", "Discussion d'un Bijou"), ConversationKind.entries.map { it.label })
        assertEquals("Tout le monde sur Bije peut le trouver, le rejoindre et lire tout l'historique.", ConversationKind.visibilityHelp(isPublic = true))
        assertEquals("Seules les personnes que tu ajoutes peuvent y entrer.", ConversationKind.visibilityHelp(isPublic = false))
    }

    @Test
    fun runsSplitOnAuthorTwoMinutesAndDay() {
        val t = date("2026-09-30T10:00:00Z")
        val chronological = listOf(
            MessageLayout.Item("tom", t),
            MessageLayout.Item("tom", t.plusSeconds(60)), // same run
            MessageLayout.Item("tom", t.plusSeconds(200)), // > 2 min after the previous: new run
            MessageLayout.Item("lea", t.plusSeconds(210)), // other author
            MessageLayout.Item("lea", t.plusSeconds(86_400)), // next day
        )
        val positions = MessageLayout.positions(chronological.reversed(), now = t.plusSeconds(86_400), zone = paris).reversed()
        assertEquals(listOf(true, false, true, true, true), positions.map { it.startsRun })
        assertEquals(listOf(false, true, true, true, true), positions.map { it.endsRun })
        assertEquals(listOf("Hier", null, null, null, "Aujourd'hui"), positions.map { it.daySeparator })
    }

    @Test
    fun aMessageDatedBeforeItsPredecessorDoesNotJoinTheRun() {
        val t = date("2026-09-30T10:00:00Z")
        val chronological = listOf(
            MessageLayout.Item("tom", t),
            MessageLayout.Item("tom", t.minusSeconds(30)), // device clock behind
        )
        val positions = MessageLayout.positions(chronological.reversed(), now = t, zone = paris)
        assertEquals(listOf(true, true), positions.map { it.startsRun })
    }

    @Test
    fun listPreviewAndAccessibilityAndTyping() {
        val mine = MessagePreview("J'arrive", isMine = true, authorName = "Moi", date = Instant.now(), status = DeliveryStatus.SENT)
        val theirs = MessagePreview("Ok", isMine = false, authorName = "Léa", date = Instant.now(), status = DeliveryStatus.SENT)
        assertEquals("Toi : J'arrive", MessageText.listPreview(mine, isGroup = true))
        assertEquals("Léa : Ok", MessageText.listPreview(theirs, isGroup = true))
        assertEquals("Ok", MessageText.listPreview(theirs, isGroup = false))
        val at = date("2026-09-30T12:05:00Z")
        fun label(authorName: String?, isMine: Boolean, kind: String, body: String, status: DeliveryStatus, receipt: ReadReceipt? = null) =
            MessageText.accessibilityLabel(authorName, isMine, at, kind, body, deleted = false, status = status, receipt = receipt, zone = paris)
        assertEquals("Message de Léa, 14 h 05 : À quelle heure ?", label("Léa", false, "text", "À quelle heure ?", DeliveryStatus.SENT))
        assertEquals("Ton message, 14 h 05 : 📷 Photo. Échec de l'envoi", label(null, true, "image", "", DeliveryStatus.FAILED))
        assertEquals("Ton message, 14 h 05 : Ok. Lu", label(null, true, "text", "Ok", DeliveryStatus.SENT, ReadReceipt(1, 1)))
        assertEquals("Ton message, 14 h 05 : Ok. Lu par 2", label(null, true, "text", "Ok", DeliveryStatus.SENT, ReadReceipt(2, 4)))
        assertEquals("Ton message, 14 h 05 : Ok", label(null, true, "text", "Ok", DeliveryStatus.SENT, ReadReceipt(0, 4)))
        assertEquals("via l’IA de Martin", MessageText.viaAgentLabel("Martin", isMine = false))
        assertEquals("via ton IA", MessageText.viaAgentLabel("Martin", isMine = true))
        assertNull(MessageText.typingLine(emptyList(), botNames = emptyList()))
        assertEquals("ia réfléchit…", MessageText.typingLine(emptyList(), botNames = listOf("ia")))
        assertEquals("iavener réfléchit…", MessageText.typingLine(emptyList(), botNames = listOf("iavener")))
        assertEquals("iada et ia réfléchissent…", MessageText.typingLine(emptyList(), botNames = listOf("iada", "ia")))
        assertEquals("Plusieurs IA réfléchissent…", MessageText.typingLine(emptyList(), botNames = listOf("iada", "ia", "iapoete")))
        assertEquals("Léa écrit…", MessageText.typingLine(listOf("Léa"), botNames = emptyList()))
        assertEquals("Léa et Tom écrivent…", MessageText.typingLine(listOf("Léa", "Tom"), botNames = emptyList()))
        assertEquals("Léa et ia écrivent…", MessageText.typingLine(listOf("Léa"), botNames = listOf("ia")))
    }

    // BrandColorTests (Swift) are not ported: they read the iOS asset catalog (ios/Bije/Assets.xcassets);
    // the Android theme colours are the app module's.
}
