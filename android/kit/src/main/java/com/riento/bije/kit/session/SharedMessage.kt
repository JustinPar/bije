package com.riento.bije.kit.session

import com.riento.bije.kit.media.AnimatedImageInfo
import com.riento.bije.kit.media.AnimatedImageSniffer
import com.riento.bije.kit.media.ImagePreparer
import com.riento.bije.kit.model.VideoDto
import com.riento.bije.kit.presentation.FileAttachment
import com.riento.bije.kit.presentation.ShareKind
import com.riento.bije.kit.presentation.SharePlan

/** A share that cannot leave, with the sheet's text (`SharePlan`). */
class ShareRefusal(val text: String) : Exception(text)

/** One message of a share from another app (`SharePlan`), ready for the outbox ([LiveSession.queueShared]). */
sealed class SharedMessage {
    class Text(val body: String) : SharedMessage()
    /** Already prepared (`ImagePreparer`). */
    class Photo(val jpeg: ByteArray, val caption: String) : SharedMessage()
    /** An own animated GIF or WebP, already checked: uploaded as is (#13). */
    class Animated(val data: ByteArray, val info: AnimatedImageInfo, val caption: String) : SharedMessage()
    class File(val data: ByteArray, val name: String, val mime: String, val caption: String) : SharedMessage()
    /**
     * An MP4, MOV or M4V prepared like in the composer (#356): [path] is the compressed MP4 already in the app's
     * storage (the outbox deletes it once sent or discarded), [poster] its JPEG.
     */
    class Video(val path: String, val poster: ByteArray?, val video: VideoDto, val caption: String) : SharedMessage()

    companion object {
        /**
         * A shared photo, video or file, as the message it makes. A photo goes the photo path: an animated GIF or
         * WebP the server accepts as is, anything else as a JPEG ≤ 2048 px. A photo that path refuses (unreadable,
         * animation over 15 Mo) and a file (another type of video included) leave as they are: [ShareRefusal] past
         * 25 Mo or when empty. An MP4, MOV or M4V is prepared by the app instead ([Video]).
         * CPU-bound: off the main thread.
         */
        fun attachment(data: ByteArray, name: String, mime: String, caption: String): SharedMessage {
            if (ShareKind.of(mime) == ShareKind.PHOTO) photo(data, caption)?.let { return it }
            if (data.size > FileAttachment.MAX_FILE_BYTES) throw ShareRefusal(SharePlan.tooLarge(name))
            if (data.isEmpty()) throw ShareRefusal(SharePlan.empty(name))
            return File(data, name, mime, caption)
        }

        private fun photo(data: ByteArray, caption: String): SharedMessage? {
            val animated = AnimatedImageSniffer.sniff(data)
            if (animated != null) {
                return runCatching { AnimatedImageSniffer.check(data, animated) }.map { Animated(data, animated, caption) }.getOrNull()
            }
            return runCatching { Photo(ImagePreparer.prepare(data).jpeg, caption) }.getOrNull()
        }
    }
}
