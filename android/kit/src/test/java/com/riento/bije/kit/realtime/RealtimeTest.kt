package com.riento.bije.kit.realtime

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.net.SocketEvent
import com.riento.bije.kit.store.Store
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Duration
import java.time.Instant

private val t: Instant = Instant.ofEpochSecond(1000)
private fun Instant.plus(seconds: Double): Instant = plusMillis((seconds * 1000).toLong())

class ReadThrottleTest {
    @Test
    fun atMostOneCallPerSecondCarryingTheHighestSeq() {
        val throttle = ReadThrottle(Duration.ofSeconds(1))
        assertEquals(ReadThrottle.Action.Send(5), throttle.offer("g", 5, t))
        assertEquals(ReadThrottle.Action.Wait(t.plus(1.0)), throttle.offer("g", 6, t.plus(0.2)))
        assertEquals(ReadThrottle.Action.None, throttle.offer("g", 9, t.plus(0.5)))
        assertEquals(ReadThrottle.Action.None, throttle.offer("g", 7, t.plus(0.6)))
        assertEquals(9L, throttle.due("g", t.plus(1.0)))
        assertNull(throttle.due("g", t.plus(1.1)))
        assertEquals("already sent", ReadThrottle.Action.None, throttle.offer("g", 9, t.plus(3.0)))
        assertEquals(ReadThrottle.Action.Send(10), throttle.offer("g", 10, t.plus(3.0)))
    }

    @Test
    fun conversationsAreIndependent() {
        val throttle = ReadThrottle(Duration.ofSeconds(1))
        assertEquals(ReadThrottle.Action.Send(1), throttle.offer("a", 1, t))
        assertEquals(ReadThrottle.Action.Send(1), throttle.offer("b", 1, t))
    }

    @Test
    fun failureAllowsResend() {
        val throttle = ReadThrottle(Duration.ofSeconds(1))
        assertEquals(ReadThrottle.Action.Send(5), throttle.offer("g", 5, t))
        throttle.sendFailed("g", 5)
        assertEquals(ReadThrottle.Action.Send(5), throttle.offer("g", 5, t.plus(2.0)))
    }
}

@RunWith(RobolectricTestRunner::class)
class ReadMarkerTest {
    @Test
    fun burstOfVisibleMessagesGivesTwoCallsAndUpdatesTheStore() = runBlocking<Unit> {
        val store = Store.inMemory()
        store.applySnapshot(Make.snapshot(lastSeq = 20, myLastRead = 1), cursor = 1)
        val api = FakeApiClient()
        val marker = ReadMarker(api, store, Make.ME, interval = Duration.ofMillis(300))
        for (seq in 2L..10L) marker.markSeen("g", seq)
        delay(700)
        assertEquals(listOf(2L, 10L), api.reads.map { it.second })
        assertEquals(10L, store.lastReadSeq("g", Make.ME))
        marker.markSeen("g", 4)
        delay(50)
        assertEquals("never re-sends a lower position", 2, api.reads.size)
    }
}

class OfflineStateTest {
    @Test
    fun bannerAfterFiveSecondsWithoutSuccess() {
        val t0 = Instant.EPOCH
        val state = OfflineState()
        assertFalse("no failure yet", state.isOffline(t0.plus(100.0)))
        state.record(false, t0)
        state.record(false, t0.plus(3.0))
        assertFalse(state.isOffline(t0.plus(4.9)))
        assertTrue(state.isOffline(t0.plus(5.0)))
        state.record(true, t0.plus(6.0))
        assertFalse(state.isOffline(t0.plus(20.0)))
    }

    @Test
    fun monitorPublishesTransitions() {
        val t0 = Instant.EPOCH
        val monitor = ConnectivityMonitor()
        monitor.report(false, t0)
        assertFalse(monitor.isOffline.value)
        monitor.tick(t0.plus(5.0))
        assertTrue(monitor.isOffline.value)
        monitor.report(true, t0.plus(6.0))
        assertFalse(monitor.isOffline.value)
    }
}

class RealtimeStateTest {
    @Test
    fun typingExpiresAfterFiveSecondsAndIgnoresMe() {
        val t0 = Instant.EPOCH
        val state = RealtimeState(Make.ME)
        state.handle(SocketEvent.Typing("g", "tom"), t0)
        state.handle(SocketEvent.Typing("g", Make.ME), t0)
        assertEquals(listOf("tom"), state.typingUsers("g", t0.plus(4.0)))
        assertEquals(emptyList<String>(), state.typingUsers("g", t0.plus(5.0)))
        state.expire(t0.plus(6.0))
        assertTrue(state.typing.value.isEmpty())
    }

    @Test
    fun presenceTransitionsAndResetOnDisconnect() {
        val state = RealtimeState(Make.ME)
        state.handle(SocketEvent.Presence("tom", true))
        assertEquals(setOf("tom"), state.online.value)
        state.handle(SocketEvent.Presence("tom", false))
        assertEquals(emptySet<String>(), state.online.value)
        state.handle(SocketEvent.Presence("tom", true))
        state.handle(SocketEvent.Disconnected)
        assertEquals(emptySet<String>(), state.online.value)
    }

    @Test
    fun typingThrottle() {
        val t0 = Instant.EPOCH
        val throttle = TypingThrottle(Duration.ofSeconds(3))
        assertTrue(throttle.shouldSend("g", t0))
        assertFalse(throttle.shouldSend("g", t0.plus(2.0)))
        assertTrue(throttle.shouldSend("g", t0.plus(3.0)))
    }
}
