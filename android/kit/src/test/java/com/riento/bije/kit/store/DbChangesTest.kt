package com.riento.bije.kit.store

import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.util.concurrent.CountDownLatch
import kotlin.concurrent.thread

/** The change counter the screens observe (#307): every committed write counts, even from concurrent writers. */
@RunWith(RobolectricTestRunner::class)
class DbChangesTest {
    @Test
    fun concurrentWritesNeverLoseAnIncrement() {
        val db = Db(null, null)
        val writers = 8
        val writesEach = 2_000
        val go = CountDownLatch(1)
        val threads = List(writers) {
            thread {
                go.await()
                repeat(writesEach) { db.write { } }
            }
        }
        go.countDown()
        threads.forEach { it.join() }
        assertEquals((writers * writesEach).toLong(), db.changes.value)
    }
}
