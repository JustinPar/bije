/// ⌘V in a conversation on the Mac: sends the clipboard's image instead of pasting text into the
/// composer, only when it is clearly an image (copied image files, or image data without text).
public enum ImagePaste {
    public static func sendsImage(hasImageFiles: Bool, hasImageData: Bool, hasText: Bool) -> Bool {
        hasImageFiles || (hasImageData && !hasText)
    }
}
