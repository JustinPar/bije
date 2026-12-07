package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.UserDto
import com.riento.bije.kit.session.graphemeCount
import com.riento.bije.kit.store.UserRecord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** EmojiInputTests, ImagePasteTests, BottomFollowTests, AvatarViewerTests and ReactionStatsPresentationTests. */
class SmallRulesTest {
    // EmojiInput

    @Test
    fun lastEmojiPicksTheLastGraphicEmoji() {
        assertEquals("🙂", EmojiInput.lastEmoji("🙂"))
        assertEquals("🙂", EmojiInput.lastEmoji("ab🙂c"))
        assertEquals("🎉", EmojiInput.lastEmoji("🙂🎉"))
        assertEquals("❤️", EmojiInput.lastEmoji("❤️")) // ❤️
        assertEquals("1️⃣", EmojiInput.lastEmoji("1️⃣")) // keycap
        assertEquals("🇫🇷", EmojiInput.lastEmoji("🇫🇷")) // flag
        val kiss = "👩🏻‍❤️‍💋‍👨🏼"
        assertEquals(kiss, EmojiInput.lastEmoji(kiss))
    }

    @Test
    fun textWithoutEmojiGivesNothing() {
        for (text in listOf("", "abc", "1", "#", "©", "  ")) assertNull(text, EmojiInput.lastEmoji(text))
    }

    /** The server refuses more than 16 scalars (Task 1). */
    @Test
    fun sequencesLongerThanTheServerLimitAreRefused() {
        val tooLong = "👨‍".repeat(8) + "👨" // 17 scalars, one character
        assertEquals(1, tooLong.graphemeCount())
        assertTrue(tooLong.codePointCount(0, tooLong.length) > EmojiInput.MAX_SCALARS)
        assertNull(EmojiInput.lastEmoji(tooLong))
    }

    // ImagePaste

    @Test
    fun copiedImageFilesAreSentEvenWithTheirNames() {
        // The Finder copies the file and its name as text: the file wins.
        assertTrue(ImagePaste.sendsImage(hasImageFiles = true, hasImageData = false, hasText = true))
    }

    @Test
    fun anImageWithoutTextIsSent() {
        // A screenshot to the clipboard, « Copier l'image » in a browser.
        assertTrue(ImagePaste.sendsImage(hasImageFiles = false, hasImageData = true, hasText = false))
    }

    @Test
    fun textStaysTextEvenWithImagesAround() {
        // Rich text from a page can carry images: paste gives the text.
        assertFalse(ImagePaste.sendsImage(hasImageFiles = false, hasImageData = true, hasText = true))
        assertFalse(ImagePaste.sendsImage(hasImageFiles = false, hasImageData = false, hasText = true))
        assertFalse(ImagePaste.sendsImage(hasImageFiles = false, hasImageData = false, hasText = false))
    }

    // BottomFollow

    @Test
    fun aListThatGrowsWhileAtTheBottomStaysThere() {
        // A photo loads (its row grows), or a message arrives, while the newest is on screen.
        assertTrue(BottomFollow.followsGrowth(oldContentHeight = 1000.0, newContentHeight = 1400.0, oldDistanceFromBottom = 0.0))
        assertTrue(BottomFollow.followsGrowth(oldContentHeight = 1000.0, newContentHeight = 1010.0, oldDistanceFromBottom = 30.0))
    }

    @Test
    fun readingHistoryIsNeverPulledDown() {
        assertFalse(BottomFollow.followsGrowth(oldContentHeight = 1000.0, newContentHeight = 1400.0, oldDistanceFromBottom = 600.0))
    }

    @Test
    fun noGrowthNoMove() {
        assertFalse(BottomFollow.followsGrowth(oldContentHeight = 1000.0, newContentHeight = 1000.0, oldDistanceFromBottom = 0.0))
        assertFalse(BottomFollow.followsGrowth(oldContentHeight = 1000.0, newContentHeight = 900.0, oldDistanceFromBottom = 0.0))
    }

    // AvatarViewer

    private fun record(id: String, name: String, avatar: String? = null, kind: String = "human") =
        UserRecord.of(UserDto(id = id, displayName = name, avatarMediaId = avatar, kind = kind))

    @Test
    fun onlyARealPhotoOpensFullScreen() {
        assertEquals("p1", AvatarViewer.mediaId(record("lea", "Léa", "p1")))
        assertNull("initials: nothing", AvatarViewer.mediaId(record("tom", "Tom")))
        assertNull("the bot is drawn with its icon, never its photo", AvatarViewer.mediaId(record("ia", "ia", "p2", "bot")))
        assertNull(AvatarViewer.mediaId(null))
    }

    @Test
    fun conversationPhotoIsTheGroupsOrTheOtherPersons() {
        val lea = record("lea", "Léa", "p1")
        val bot = record("ia", "ia", "p2", "bot")
        assertEquals("g", AvatarViewer.conversationMediaId(isGroup = true, groupPhoto = "g", other = null))
        assertNull(AvatarViewer.conversationMediaId(isGroup = true, groupPhoto = null, other = lea))
        assertEquals("p1", AvatarViewer.conversationMediaId(isGroup = false, groupPhoto = null, other = lea))
        assertNull("the bot: its icon", AvatarViewer.conversationMediaId(isGroup = false, groupPhoto = null, other = bot))
    }

    // ReactionStats

    @Test
    fun unknownPersonIsSomeone() {
        assertEquals("Quelqu'un", ReactionStats.displayName(null))
        assertEquals("Léa", ReactionStats.displayName(record("lea", "Léa")))
    }

    @Test
    fun evolutionAgainstThePreviousPeriod() {
        assertEquals("+4 vs période précédente", ReactionStats.evolution(current = 7, previous = 3))
        assertEquals("−3 vs période précédente", ReactionStats.evolution(current = 2, previous = 5))
        assertEquals("= période précédente", ReactionStats.evolution(current = 4, previous = 4))
        assertNull("no previous period for « Depuis le début »", ReactionStats.evolution(current = 4, previous = null))
    }

    @Test
    fun starMessageTextKeepsAPhotoCaption() {
        assertEquals("Le gâteau", ReactionStats.starText(kind = "text", body = "Le gâteau"))
        assertEquals("📷 Photo", ReactionStats.starText(kind = "image", body = ""))
        assertEquals("📷 Photo", ReactionStats.starText(kind = "image", body = "  "))
        assertEquals("📷 À la plage", ReactionStats.starText(kind = "image", body = "À la plage"))
    }
}
