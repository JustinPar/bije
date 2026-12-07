package com.riento.bije.kit.presentation

/**
 * Pasting in a conversation: sends the clipboard's image instead of pasting text into the
 * composer, only when it is clearly an image (copied image files, or image data without text).
 */
object ImagePaste {
    fun sendsImage(hasImageFiles: Boolean, hasImageData: Boolean, hasText: Boolean): Boolean =
        hasImageFiles || (hasImageData && !hasText)
}
