package com.riento.bije.calendar

import android.content.Context
import android.util.Log
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.session.CalendarSyncer
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.store.observeCalendarFollowed
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The Bijoux 📅 put in the calendar follow them (spec 2026-10-21-bijou-calendar-sync-design.md), while the process
 * lives: at each session start, at each change of a linked Bijou in the cache, at each 404, when the app comes to the
 * foreground (an event may have been deleted by hand meanwhile), and after a Bijou push ([afterBijouPush]). Nothing
 * runs with the process stopped: the next start catches up.
 */
class CalendarFollower(context: Context) {
    val writer = ContractCalendar(context)
    private val wakes = MutableStateFlow(0L)
    private val syncers = java.util.IdentityHashMap<LiveSession, CalendarSyncer>()

    /** One syncer per session (one per account, multi-server), shared by the screens and the runner (its calls take turns). */
    @Synchronized
    fun syncer(live: LiveSession): CalendarSyncer =
        syncers.getOrPut(live) { CalendarSyncer(live.store, writer, live.bijoux::calendarEvent) }

    /** Back on screen, or access just granted: a pass. */
    fun wake() {
        wakes.value++
    }

    /** Every account's session (multi-server): each follows its own Bijoux, in its own store. */
    fun run(scope: CoroutineScope, sessions: StateFlow<Map<String, LiveSession>>) {
        scope.launch {
            sessions.collectLatest { lives ->
                synchronized(this@CalendarFollower) { syncers.keys.retainAll(lives.values.toSet()) }
                kotlinx.coroutines.coroutineScope {
                    for (live in lives.values) launch { follow(live) }
                }
            }
        }
    }

    private suspend fun follow(live: LiveSession) = kotlinx.coroutines.coroutineScope {
        val syncer = syncer(live)
        // A linked Bijou missing from the cache is refetched once per session: a 404 then deletes its event.
        val refetched = mutableSetOf<String>()
        combine(live.store.observeCalendarFollowed(), live.bijoux.unavailable, wakes) { _, gone, _ -> gone }.collect { gone ->
            val unknown = pass(syncer, gone)
            for (id in unknown) if (refetched.add(id)) launch { suspendRunCatching { live.bijoux.refresh(id) } }
        }
    }

    /**
     * A Bijou push (changed time or place, cancelled), maybe with the app closed: the Bijou is refetched and its event
     * rewritten before the push returns. Blocking, on the push's thread.
     */
    suspend fun afterBijouPush(live: LiveSession, bijouId: String) {
        if (live.store.calendarLink(bijouId) == null) return
        suspendRunCatching { live.bijoux.refresh(bijouId) }
        pass(syncer(live), live.bijoux.unavailable.value)
    }

    private suspend fun pass(syncer: CalendarSyncer, gone: Set<String>): List<String> = withContext(Dispatchers.IO) {
        try {
            syncer.reconcile(gone)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // Access taken back mid-pass, a provider error: the links stay for the next pass.
            Log.w("Bije", "calendar pass failed", e)
            emptyList()
        }
    }
}
