package com.riento.bije.kit

import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class ToolchainTest {
    @Test
    fun contractFixturesAreReachable() {
        val dir = File(System.getProperty("bije.contractFixtures") ?: "")
        assertTrue("missing $dir", File(dir, "session.json").isFile)
    }
}
