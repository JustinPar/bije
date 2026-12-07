/// When the Mac app counts as « in the foreground » (socket open, messages marked read): frontmost,
/// its window visible (not closed, minimized or covered), and the screen unlocked. Otherwise it
/// behaves like the iPhone in the background.
public enum MacForeground {
    /// The socket stays open (messages, « en train d'écrire » shown live) while the window is visible,
    /// even behind another app; only `isForeground` marks messages read.
    public static func showsLive(windowVisible: Bool, screenLocked: Bool) -> Bool {
        windowVisible && !screenLocked
    }

    public static func isForeground(appActive: Bool, windowVisible: Bool, screenLocked: Bool) -> Bool {
        appActive && windowVisible && !screenLocked
    }
}
