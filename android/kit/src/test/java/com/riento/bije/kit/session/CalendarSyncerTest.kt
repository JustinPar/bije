package com.riento.bije.kit.session

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.presentation.CalendarSync
import com.riento.bije.kit.store.CalendarLink
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.StoreWipedException
import com.riento.bije.kit.store.observeCalendarLink
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** The event 📅 put in the calendar follows its Bijou (#255): the reconciler and the links, with a fake calendar. */
@RunWith(RobolectricTestRunner::class)
class CalendarSyncerTest {
    private val server = "https://bije.pariente.org"
    private val store = Store.inMemory()
    private val calendar = FakeCalendar()
    private val syncer = CalendarSyncer(store, calendar) { BijouRules.calendarEvent(it, server) }
    private val rob: BijouDto = BijeJson.decodeFromString(BijouDto.serializer(), Fixture.text("bijou")).copy(myStatus = BijouStatus.GOING)
    private val now = Instant.parse("2026-10-20T10:00:00Z")

    private fun cache(bijou: BijouDto) = store.saveBijoux(listOf(bijou), now = now)

    private fun added(): Long {
        cache(rob)
        assertEquals(CalendarSyncer.AddOutcome.ADDED, syncer.add(rob))
        return store.calendarLink(rob.id)!!.eventId
    }

    @Test
    fun addCreatesTheEventAndLinksIt() = runBlocking {
        val id = added()
        assertEquals(BijouRules.calendarEvent(rob, server), calendar.events[id])
        assertEquals(CalendarLink(rob.id, id, CalendarSync.fingerprint(BijouRules.calendarEvent(rob, server))), store.calendarLink(rob.id))
        assertEquals(id, store.observeCalendarLink(rob.id).first()?.eventId)
    }

    @Test
    fun withoutAccessNothingIsWrittenAndLinksStay() {
        calendar.access = false
        assertEquals(CalendarSyncer.AddOutcome.NO_ACCESS, syncer.add(rob))
        assertTrue(calendar.events.isEmpty())
        assertNull(store.calendarLink(rob.id))

        // Granted, added, then revoked in the system settings: the Bijou changes, nothing is written, the link stays.
        calendar.access = true
        val id = added()
        calendar.access = false
        cache(rob.copy(title = "Les 31 ans de Rob"))
        val writes = calendar.writes
        assertEquals(emptyList<String>(), syncer.reconcile(gone = emptySet()))
        assertEquals(BijouRules.calendarEvent(rob, server), calendar.events[id])
        assertEquals(writes, calendar.writes)
        assertNotNull(store.calendarLink(rob.id))
        // Given back: the next pass catches up.
        calendar.access = true
        syncer.reconcile(gone = emptySet())
        assertEquals("💎 Les 31 ans de Rob", calendar.events[id]!!.title)
    }

    @Test
    fun anEventDeletedByHandIsForgottenNeverRecreated() {
        val id = added()
        calendar.events.remove(id)
        cache(rob.copy(location = "Ailleurs"))
        syncer.reconcile(gone = emptySet())
        assertNull(store.calendarLink(rob.id))
        assertTrue(calendar.events.isEmpty())
        syncer.reconcile(gone = emptySet())
        assertTrue(calendar.events.isEmpty())
    }

    @Test
    fun severalChangesMakeOneUpdateWithTheLatestValues() {
        val id = added()
        val writes = calendar.writes
        cache(rob.copy(startsAt = rob.startsAt.plusSeconds(3600)))
        cache(rob.copy(startsAt = rob.startsAt.plusSeconds(7200), location = "Le Perchoir"))
        syncer.reconcile(gone = emptySet())
        assertEquals(writes + 1, calendar.writes)
        val latest = BijouRules.calendarEvent(store.bijou(rob.id)!!, server)
        assertEquals(latest, calendar.events[id])
        assertEquals(CalendarSync.fingerprint(latest), store.calendarLink(rob.id)!!.fingerprint)
        // Nothing new: nothing written.
        syncer.reconcile(gone = emptySet())
        assertEquals(writes + 1, calendar.writes)
    }

    @Test
    fun aBijouGoneForMeDeletesTheEvent() {
        added()
        store.deleteBijou(rob.id)
        assertEquals("not cached, not known gone: refetch it first", listOf(rob.id), syncer.reconcile(gone = emptySet()))
        assertEquals(1, calendar.events.size)
        syncer.reconcile(gone = setOf(rob.id))
        assertTrue(calendar.events.isEmpty())
        assertNull(store.calendarLink(rob.id))
    }

    @Test
    fun cancelledOrDeclinedDeletesMaybeKeeps() {
        val id = added()
        cache(rob.copy(myStatus = BijouStatus.MAYBE, title = "Changé"))
        syncer.reconcile(gone = emptySet())
        assertEquals("💎 Changé", calendar.events[id]!!.title)
        cache(rob.copy(myStatus = BijouStatus.DECLINED))
        syncer.reconcile(gone = emptySet())
        assertTrue(calendar.events.isEmpty())
        assertNull(store.calendarLink(rob.id))

        val again = added()
        cache(rob.copy(cancelledAt = now))
        syncer.reconcile(gone = emptySet())
        assertNull(calendar.events[again])
        assertNull(store.calendarLink(rob.id))
    }

    @Test
    fun addAttachesToAnEventCarryingTheBijouLink() {
        // Another device sharing this calendar, or a frozen copy from before: same link in the notes, older values.
        val other = calendar.insert(BijouRules.calendarEvent(rob.copy(title = "Ancien"), server))
        cache(rob)
        assertEquals(CalendarSyncer.AddOutcome.ADDED, syncer.add(rob))
        assertEquals(1, calendar.events.size)
        assertEquals(other, store.calendarLink(rob.id)!!.eventId)
        assertEquals(BijouRules.calendarEvent(rob, server), calendar.events[other])
    }

    @Test
    fun openingThePageAttachesAnExistingEventOnly() {
        cache(rob)
        syncer.attachIfPresent(rob)
        assertNull("nothing to attach to: nothing created", store.calendarLink(rob.id))
        assertTrue(calendar.events.isEmpty())
        val other = calendar.insert(BijouRules.calendarEvent(rob, server))
        syncer.attachIfPresent(rob.copy(myStatus = BijouStatus.DECLINED))
        assertNull("never attach what would be deleted at once", store.calendarLink(rob.id))
        syncer.attachIfPresent(rob)
        assertEquals(other, store.calendarLink(rob.id)!!.eventId)
    }

    @Test
    fun removeDeletesTheEventAndTheLink() {
        added()
        syncer.remove(rob.id)
        assertTrue(calendar.events.isEmpty())
        assertNull(store.calendarLink(rob.id))
    }

    @Test
    fun noWritableCalendar() {
        calendar.writable = false
        assertEquals(CalendarSyncer.AddOutcome.NO_CALENDAR, syncer.add(rob))
        assertNull(store.calendarLink(rob.id))
    }

    @Test
    fun aResyncKeepsTheLinksALogoutForgetsThem() {
        added()
        store.purgeMirror()
        assertNotNull(store.calendarLink(rob.id))
        store.wipeAll()
        assertNull(store.calendarLink(rob.id))
    }

    @Test
    fun aLinkSavedAfterTheLogoutIsDropped() {
        val generation = store.generation
        store.wipeAll()
        try {
            store.saveCalendarLink(CalendarLink(rob.id, 1, "a"), generation = generation)
            fail("expected StoreWipedException")
        } catch (_: StoreWipedException) {
        }
        assertNull(store.calendarLink(rob.id))
    }

    /** Events by id; the notes hold the Bijou's link, as 📅 writes them. */
    private class FakeCalendar : CalendarWriter {
        val events = mutableMapOf<Long, BijouRules.CalendarEvent>()
        var access = true
        var writable = true
        var writes = 0
        private var next = 1L

        fun insert(event: BijouRules.CalendarEvent): Long = next++.also { events[it] = event }

        private fun write() {
            if (!access) throw SecurityException("no calendar access")
            writes++
        }

        override fun hasAccess() = access
        override fun exists(eventId: Long) = eventId in events
        override fun find(url: String): Long? = events.entries.firstOrNull { it.value.notes.contains(url) }?.key
        override fun create(event: BijouRules.CalendarEvent): Long? {
            if (!writable) return null
            write()
            return insert(event)
        }
        override fun update(eventId: Long, event: BijouRules.CalendarEvent): Boolean {
            write()
            if (eventId !in events) return false
            events[eventId] = event
            return true
        }
        override fun delete(eventId: Long) {
            write()
            events.remove(eventId)
        }
    }
}
