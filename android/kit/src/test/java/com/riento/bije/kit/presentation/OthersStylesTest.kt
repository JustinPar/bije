package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.ConversationSettingsDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.presentation.OthersStyles.Choice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** « Styles des autres »: my choice for a conversation, else my general setting (spec 2026-10-20). */
class OthersStylesTest {
    private val settings = SettingsDto(
        showOthersStyles = false,
        conversations = listOf(ConversationSettingsDto("shown", true), ConversationSettingsDto("hidden", false)),
    )

    @Test
    fun theConversationsChoiceWinsOverTheGeneralOne() {
        assertTrue(settings.showOthersStyles("shown"))
        assertFalse(settings.showOthersStyles("hidden"))
        assertFalse("no choice: the general one", settings.showOthersStyles("other"))
        val on = settings.copy(showOthersStyles = true)
        assertTrue(on.showOthersStyles("other"))
        assertFalse("masked here even when shown elsewhere", on.showOthersStyles("hidden"))
        assertFalse("settings unknown: off by default", SettingsDto().showOthersStyles("other"))
    }

    @Test
    fun aChoiceIsSetReplacedOrRemoved() {
        assertEquals(true, settings.withOthersStylesChoice("other", true).othersStylesChoice("other"))
        val replaced = settings.withOthersStylesChoice("shown", false)
        assertEquals(false, replaced.othersStylesChoice("shown"))
        assertEquals("one entry per conversation", 2, replaced.conversations?.size)
        val removed = settings.withOthersStylesChoice("shown", null)
        assertNull(removed.othersStylesChoice("shown"))
        assertEquals(listOf(ConversationSettingsDto("hidden", false)), removed.conversations)
        assertEquals("the general one is kept", settings.showOthersStyles, removed.showOthersStyles)
    }

    @Test
    fun theMenuShowsTheCurrentChoiceAndRecallsTheGeneralOne() {
        assertEquals(Choice.SHOWN, OthersStyles.choice(settings, "shown"))
        assertEquals(Choice.HIDDEN, OthersStyles.choice(settings, "hidden"))
        assertEquals(Choice.AS_SETTINGS, OthersStyles.choice(settings, "other"))
        assertEquals("Comme dans Réglages (masqués)", OthersStyles.label(Choice.AS_SETTINGS, general = false))
        assertEquals("Comme dans Réglages (affichés)", OthersStyles.label(Choice.AS_SETTINGS, general = true))
        assertEquals("Affichés", OthersStyles.label(Choice.SHOWN, general = false))
        assertEquals("Masqués", OthersStyles.label(Choice.HIDDEN, general = true))
        assertEquals("the first entry removes my choice", listOf(null, true, false), Choice.entries.map { it.show })
    }
}
