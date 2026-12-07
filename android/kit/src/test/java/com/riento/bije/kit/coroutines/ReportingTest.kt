package com.riento.bije.kit.coroutines

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ReportingTest {
    @Test
    fun suspendRunCatchingKeepsTheValue() = runTest {
        assertEquals(3, suspendRunCatching { 1 + 2 }.getOrNull())
    }

    @Test
    fun suspendRunCatchingTurnsOtherErrorsIntoFailures() = runTest {
        val error = IllegalStateException("boom")
        val result = suspendRunCatching { throw error }
        assertSame(error, result.exceptionOrNull())
    }

    @Test
    fun suspendRunCatchingRethrowsCancellation() = runTest {
        try {
            suspendRunCatching { throw CancellationException("left the screen") }
            fail("the cancellation was swallowed")
        } catch (e: CancellationException) {
            assertEquals("left the screen", e.message)
        }
    }

    @Test
    fun launchReportingReportsOtherErrors() = runTest {
        val reported = mutableListOf<Throwable>()
        val error = IllegalArgumentException("refused")
        launchReporting(onError = { reported += it }) { throw error }
        advanceUntilIdle()
        assertEquals(listOf<Throwable>(error), reported)
    }

    @Test
    fun launchReportingDoesNotReportACancelledJob() = runTest {
        val reported = mutableListOf<Throwable>()
        val started = CompletableDeferred<Unit>()
        val job = launchReporting(onError = { reported += it }) {
            started.complete(Unit)
            awaitCancellation()
        }
        started.await()
        job.cancel()
        job.join()
        assertTrue(job.isCancelled)
        assertTrue(reported.isEmpty())
    }

    @Test
    fun collectReportingKeepsHandlingAfterAFailedValue() = runTest {
        val reported = mutableListOf<Throwable>()
        val handled = mutableListOf<Int>()
        val error = IllegalStateException("bad event")
        flowOf(1, 2, 3).collectReporting(onError = { reported += it }) {
            if (it == 1) throw error
            handled += it
        }
        assertEquals(listOf(2, 3), handled)
        assertEquals(listOf<Throwable>(error), reported)
    }

    @Test
    fun collectReportingRethrowsCancellation() = runTest {
        val reported = mutableListOf<Throwable>()
        try {
            flowOf(1).collectReporting(onError = { reported += it }) { throw CancellationException("stopped") }
            fail("the cancellation was swallowed")
        } catch (e: CancellationException) {
            assertEquals("stopped", e.message)
        }
        assertTrue(reported.isEmpty())
    }
}
