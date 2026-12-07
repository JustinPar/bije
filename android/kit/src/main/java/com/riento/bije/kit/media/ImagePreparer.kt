package com.riento.bije.kit.media

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import com.riento.bije.kit.session.ImagePreparationException
import java.io.ByteArrayOutputStream
import kotlin.math.max
import kotlin.math.roundToInt

class PreparedImage(val jpeg: ByteArray, val width: Int, val height: Int)

/**
 * Turns any photo the picker hands us (HEIF, PNG with alpha, 50 MP...) into what `POST /media`
 * accepts and stores well (BijeKit `ImagePreparer`): JPEG, EXIF orientation applied to the pixels,
 * longest side at most 2048 px, no metadata (GPS included), transparency on white.
 */
object ImagePreparer {
    const val MAX_PIXEL_SIZE = 2048
    const val QUALITY = 85

    fun prepare(data: ByteArray, maxPixelSize: Int = MAX_PIXEL_SIZE): PreparedImage {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) throw ImagePreparationException(unreadable = true)
        // Decode at the smallest power-of-two reduction still at least the target size (saves memory).
        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxPixelSize) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: throw ImagePreparationException(unreadable = true)
        val oriented = applyOrientation(decoded, orientation(data))
        val scale = minOf(1.0, maxPixelSize.toDouble() / max(oriented.width, oriented.height))
        val width = max(1, (oriented.width * scale).roundToInt())
        val height = max(1, (oriented.height * scale).roundToInt())
        // Opaque copy: transparent areas become white (JPEG has no alpha; the server would turn them black).
        val output = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        Canvas(output).apply {
            drawColor(Color.WHITE)
            drawBitmap(Bitmap.createScaledBitmap(oriented, width, height, true), 0f, 0f, null)
        }
        val jpeg = ByteArrayOutputStream()
        if (!output.compress(Bitmap.CompressFormat.JPEG, QUALITY, jpeg)) throw ImagePreparationException(unreadable = false)
        return PreparedImage(jpeg.toByteArray(), width, height)
    }

    private fun orientation(data: ByteArray): Int = runCatching {
        ExifInterface(data.inputStream()).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

    private fun applyOrientation(bitmap: Bitmap, orientation: Int): Bitmap {
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { matrix.setRotate(90f); matrix.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> { matrix.setRotate(-90f); matrix.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
            else -> return bitmap
        }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }
}
