package com.riento.bije.kit.presentation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AuthorColorTest {
    /** FNV-1a (32 bit) of the UTF-8 id, modulo 8. Pinned: a refactor must not reshuffle everyone's colour. */
    @Test
    fun indexIsStableAndPinned() {
        assertEquals(2, AuthorColor.index("00000000-0000-4000-8000-000000000001"))
        assertEquals(3, AuthorColor.index("tom"))
        assertEquals(1, AuthorColor.index("lea"))
        assertEquals(7, AuthorColor.index("me"))
        assertEquals("ids compare case-insensitively", AuthorColor.index("tom"), AuthorColor.index("TOM"))
    }

    @Test
    fun idsSpreadOverTheWholePalette() {
        val ids = (0L until 50L).map { "%08x-0000-4000-8000-%012x".format(it, it * 7919) }
        assertEquals(AuthorColor.palette.size, ids.map(AuthorColor::index).toSet().size)
    }

    /** Names are drawn on the screen background: white in light mode, black in dark mode. */
    @Test
    fun everyColourIsAaTextOnTheScreenBackground() {
        AuthorColor.palette.forEachIndexed { index, pair ->
            assertTrue("light $index", Contrast.ratio(pair.light, RGB.WHITE) >= Contrast.AA_TEXT)
            assertTrue("dark $index", Contrast.ratio(pair.dark, RGB.BLACK) >= Contrast.AA_TEXT)
        }
    }

    @Test
    fun pairForAUserIsItsPaletteEntry() {
        assertEquals(AuthorColor.palette[3], AuthorColor.pair("tom"))
        assertEquals(0xFF2E7D32.toInt(), AuthorColor.palette[2].light.argb)
    }
}
