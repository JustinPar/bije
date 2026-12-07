package com.riento.bije.kit.model

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LinkPreviewDtoTest {
    /** A card opens only a web page: `javascript:` and other schemes from a page's tags give no URL. */
    @Test
    fun webUrlIsHttpOnly() {
        assertEquals("https://exemple.fr/a", LinkPreviewDto("https://exemple.fr/a").webUrl)
        assertEquals("HTTP://exemple.fr", LinkPreviewDto("HTTP://exemple.fr").webUrl)
        assertNull(LinkPreviewDto("javascript:alert(1)").webUrl)
        assertNull(LinkPreviewDto(" javascript:alert(1)").webUrl)
        assertNull(LinkPreviewDto("data:text/html,x").webUrl)
        assertNull(LinkPreviewDto("httpx://exemple.fr").webUrl)
        assertNull(LinkPreviewDto("").webUrl)
    }
}
