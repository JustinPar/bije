package com.riento.bije.kit.presentation

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** A Bijou's link opens the app: the shared cases (`contract/cases/app_links.json`). */
class AppLinkTest {
    @Test
    fun linksMatchTheSharedCases() {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        val cases = Json.parseToJsonElement(fixtures.parentFile.resolve("cases/app_links.json").readText()).jsonObject
        val links = cases.getValue("links").jsonArray.map { it.jsonObject }
        assertTrue(links.isNotEmpty())
        for (link in links) {
            val server = link.getValue("server").jsonPrimitive.content
            val url = link.getValue("url").jsonPrimitive.content
            val bijou = link.getValue("bijou").jsonPrimitive.contentOrNull
            assertEquals("$server $url", bijou?.let(AppLink::Bijou), AppLink.parse(url, server))
        }
    }
}
