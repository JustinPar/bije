package com.riento.bije.ui.conversation

import androidx.test.core.app.ApplicationProvider
import android.content.Context
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class FileOpenerTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()

    /** The files opened by an account leave the phone with it (#147); the rest of the cache stays. */
    @Test
    fun clearCacheRemovesTheOpenedFilesOnly() {
        val opened = FileOpener.cachedFile(context, "m1", "compte rendu.pdf").apply { parentFile?.mkdirs(); writeText("pdf") }
        val other = java.io.File(context.cacheDir, "camera/photo.jpg").apply { parentFile?.mkdirs(); writeText("jpg") }
        FileOpener.clearCache(context)
        assertFalse(opened.exists())
        assertTrue(other.exists())
    }
}
