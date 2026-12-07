package com.riento.bije.kit.media

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import androidx.exifinterface.media.ExifInterface
import com.riento.bije.kit.session.ImagePreparationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode
import java.io.ByteArrayOutputStream
import java.io.File

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ImagePreparerTest {
    private fun encode(bitmap: Bitmap, format: Bitmap.CompressFormat = Bitmap.CompressFormat.JPEG): ByteArray =
        ByteArrayOutputStream().also { bitmap.compress(format, 95, it) }.toByteArray()

    private fun bitmap(width: Int, height: Int, color: Int = Color.RED, config: Bitmap.Config = Bitmap.Config.ARGB_8888) =
        Bitmap.createBitmap(width, height, config).apply { eraseColor(color) }

    private fun isJpeg(data: ByteArray) = data.size > 3 && data[0] == 0xFF.toByte() && data[1] == 0xD8.toByte()

    @Test
    fun largeImageBecomesJpegAtMost2048() {
        val prepared = ImagePreparer.prepare(encode(bitmap(4000, 3000)))
        assertTrue(isJpeg(prepared.jpeg))
        assertEquals(2048, prepared.width)
        assertEquals(1536, prepared.height)
        val decoded = BitmapFactory.decodeByteArray(prepared.jpeg, 0, prepared.jpeg.size)
        assertEquals(2048, decoded.width)
    }

    @Test
    fun smallImageIsNotUpscaled() {
        val prepared = ImagePreparer.prepare(encode(bitmap(300, 200)))
        assertEquals(300, prepared.width)
        assertEquals(200, prepared.height)
    }

    @Test
    fun transparentPngBecomesOpaqueWhite() {
        val prepared = ImagePreparer.prepare(encode(bitmap(10, 10, Color.TRANSPARENT), Bitmap.CompressFormat.PNG))
        assertTrue(isJpeg(prepared.jpeg))
        val pixel = BitmapFactory.decodeByteArray(prepared.jpeg, 0, prepared.jpeg.size).getPixel(5, 5)
        assertTrue("white, got ${Integer.toHexString(pixel)}", Color.red(pixel) > 240 && Color.green(pixel) > 240 && Color.blue(pixel) > 240)
    }

    @Test
    fun exifOrientationIsAppliedToPixels() {
        // A 40×20 landscape JPEG tagged "rotate 90": the prepared image is 20×40 portrait, without EXIF.
        val file = File.createTempFile("bije", ".jpg")
        file.writeBytes(encode(bitmap(40, 20)))
        ExifInterface(file).apply { setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_ROTATE_90.toString()); saveAttributes() }
        val prepared = ImagePreparer.prepare(file.readBytes())
        file.delete()
        assertEquals(20, prepared.width)
        assertEquals(40, prepared.height)
        val exif = ExifInterface(prepared.jpeg.inputStream())
        assertEquals(ExifInterface.ORIENTATION_UNDEFINED, exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_UNDEFINED))
    }

    @Test
    fun garbageIsRejected() {
        try {
            ImagePreparer.prepare(byteArrayOf(1, 2, 3, 4))
            fail("expected unreadable")
        } catch (e: ImagePreparationException) {
            assertTrue(e.unreadable)
        }
    }
}
