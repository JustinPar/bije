package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.UserDto
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.UserRecord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class MessageStyleTest {
    private fun user(bubble: String?, text: String?, font: String?) =
        UserRecord.of(UserDto(id = "lea", displayName = "Léa", bubbleColor = bubble, textColor = text, font = font))

    private fun rgb(hex: String) = RGB.fromHex(hex)!!

    @Test
    fun othersStylesCanBeHiddenButNeverMine() {
        val style = MessageStyle.presets[1]
        assertEquals(style, MessageStyle.displayed(style, isMine = true, showOthers = true))
        assertEquals("my bubble keeps my style", style, MessageStyle.displayed(style, isMine = true, showOthers = false))
        assertEquals(style, MessageStyle.displayed(style, isMine = false, showOthers = true))
        assertNull("default bubble for others", MessageStyle.displayed(style, isMine = false, showOthers = false))
        assertNull(MessageStyle.displayed(null, isMine = false, showOthers = true))
    }

    @Test
    fun presetsAreReadable() {
        assertTrue(MessageStyle.presets.size >= 6)
        MessageStyle.presets.forEachIndexed { index, preset -> assertTrue("preset $index", preset.contrast >= Contrast.AA_TEXT) }
    }

    @Test
    fun styleFromAUser() {
        assertNull("no style: default bubbles", MessageStyle.of(user(null, null, null)))
        val style = MessageStyle.of(user("#FFD60A", "#1C1C1E", "serif"))
        assertEquals(MessageStyle(rgb("#FFD60A"), rgb("#1C1C1E"), MessageStyle.Typeface.SERIF), style)
        assertEquals(
            "an unknown font falls back to the standard one",
            MessageStyle.Typeface.STANDARD, MessageStyle.of(user("#FFD60A", "#1C1C1E", "comic"))?.typeface,
        )
    }

    /** A stored pair that is not readable (old data, manual edit) is never drawn. */
    @Test
    fun unreadableStoredStyleIsIgnored() {
        assertNull(MessageStyle.of(user("#777777", "#FFFFFF", "default")))
        assertNull(MessageStyle.of(user("#FFD60A", "pas une couleur", "default")))
    }

    /** Same boundary as the server (`server/src/style.rs`): #767676 on white passes, #777777 does not. */
    @Test
    fun contrastBoundaryMatchesTheServer() {
        assertTrue(MessageStyle(rgb("#767676"), RGB.WHITE).isReadable)
        assertFalse(MessageStyle(rgb("#777777"), RGB.WHITE).isReadable)
    }

    /**
     * The colour picker gives unrounded components; the server checks the stored #RRGGBB. A grey
     * of 118.6/255 is 4.5036:1 against white as is, but is saved as #777777 (under 4.5:1), so the
     * app must refuse it too.
     */
    @Test
    fun contrastIsCheckedOnTheStoredHex() {
        val grey = 118.6 / 255
        val style = MessageStyle(RGB(grey, grey, grey), RGB.WHITE)
        assertTrue("raw pair passes", Contrast.ratio(style.bubble, style.text) >= Contrast.AA_TEXT)
        assertEquals("#777777", style.bubble.hex)
        assertFalse("the stored pair is refused by the server", style.isReadable)
        assertTrue(style.contrast < Contrast.AA_TEXT)
        val justBelow = 118.4 / 255 // stored as #767676, readable
        assertTrue(MessageStyle(RGB(justBelow, justBelow, justBelow), RGB.WHITE).isReadable)
    }

    @Test
    fun hexRoundTrip() {
        assertEquals("#1F4FFF", RGB.fromHex("#1f4fff")?.hex)
        assertEquals("#FFFFFF", RGB.WHITE.hex)
        assertEquals("clamped", "#FF0080", RGB(1.2, -0.1, 0.5).hex)
        assertEquals(0xFF1F4FFF.toInt(), rgb("1F4FFF").argb)
    }

    /** Review Focus 1: a server older than styles sends users without the three keys. */
    @Test
    fun userWithoutStyleFieldsDecodes() {
        val old = """{"id":"u1","display_name":"Léa","avatar_media_id":null,"kind":"human"}"""
        val user = BijeJson.decodeFromString(UserDto.serializer(), old)
        assertNull(user.bubbleColor)
        assertNull(user.textColor)
        assertNull(user.font)
        val new = """{"id":"u1","display_name":"Léa","avatar_media_id":null,"kind":"human","bubble_color":"#FFD60A","text_color":"#1C1C1E","font":"rounded"}"""
        assertEquals("rounded", BijeJson.decodeFromString(UserDto.serializer(), new).font)
    }

    @Test
    fun storeKeepsTheStyle() {
        val store = Store.inMemory()
        val snapshot = Make.snapshot().let { s ->
            s.copy(users = s.users.mapIndexed { i, u -> if (i == 1) u.copy(bubbleColor = "#FFD60A", textColor = "#1C1C1E", font = "rounded") else u })
        }
        store.applySnapshot(snapshot, cursor = 5)
        val tom = store.db.read { Queries.user(it, "tom") }!!
        assertEquals(MessageStyle.Typeface.ROUNDED, MessageStyle.of(tom)?.typeface)
    }

    // Not ported here: testProfileRequestEncodesTheMessageStyle (request encoding, net/model tests),
    // testSettingAMessageStyleStoresTheServerAnswer, testResettingTheMessageStyleSendsNull,
    // testAServerWithoutMessageStylesIsReported and testARefusedStyleHasOneFrenchMessage (LiveSession and
    // UserFacingError, session area).
}
