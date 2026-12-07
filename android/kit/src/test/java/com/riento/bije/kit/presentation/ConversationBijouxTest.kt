package com.riento.bije.kit.presentation

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.ConversationBijouxResponse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The « Bijoux » section of a conversation's « Infos » (spec 2026-11-20-conversation-bijoux-design.md). */
class ConversationBijouxTest {
    private val bijou: BijouDto = Fixture.decode<ConversationBijouxResponse>("conversation_bijoux").bijoux.single()
    private fun bijoux(count: Int) = (1..count).map { bijou.copy(id = "b$it") }

    @Test
    fun hiddenUntilAListWithABijouCame() {
        assertFalse(ConversationBijoux.shows(null))
        assertFalse(ConversationBijoux.shows(emptyList()))
        assertTrue(ConversationBijoux.shows(bijoux(1)))
        assertEquals("Bijoux", ConversationBijoux.TITLE)
    }

    @Test
    fun upToThreeRowsThenSeeThemAll() {
        assertEquals(listOf("b1"), ConversationBijoux.rows(bijoux(1)).map { it.id })
        assertNull(ConversationBijoux.seeAll(bijoux(1)))
        assertEquals(listOf("b1", "b2", "b3"), ConversationBijoux.rows(bijoux(3)).map { it.id })
        assertNull(ConversationBijoux.seeAll(bijoux(3)))
        // Past three: the first three, in the server's order, then « Voir les 4 Bijoux ».
        assertEquals(listOf("b1", "b2", "b3"), ConversationBijoux.rows(bijoux(4)).map { it.id })
        assertEquals("Voir les 4 Bijoux", ConversationBijoux.seeAll(bijoux(4)))
        assertEquals("Voir les 7 Bijoux", ConversationBijoux.seeAll(bijoux(7)))
    }

    @Test
    fun aChangeReloadsOnlyWhenOneOfItsBijouxIsShown() {
        assertTrue(ConversationBijoux.reloads(bijoux(5), "b5"))
        assertFalse(ConversationBijoux.reloads(bijoux(5), "other"))
        assertFalse(ConversationBijoux.reloads(null, "b1"))
    }
}
