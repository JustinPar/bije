import os

/// One `Logger` per subsystem of the app (#287), read in Console.app or `log stream --predicate
/// 'subsystem == "com.riento.bije"'`. Interpolated values stay private (redacted outside a debugger)
/// unless marked `.public`: never mark message text, tokens or names public.
public enum Log {
    public static let subsystem = "com.riento.bije"

    /// Opening the local database.
    public static let store = Logger(subsystem: subsystem, category: "store")
    /// `/sync` passes and what they refresh.
    public static let sync = Logger(subsystem: subsystem, category: "sync")
    /// The outbox: sends and uploads waiting to go.
    public static let outbox = Logger(subsystem: subsystem, category: "outbox")
    /// APNs registration and pushes.
    public static let push = Logger(subsystem: subsystem, category: "push")
    /// Other HTTP calls (read positions…).
    public static let api = Logger(subsystem: subsystem, category: "api")
    /// The conversations offered in the share sheet.
    public static let share = Logger(subsystem: subsystem, category: "share")
    /// The WebSocket.
    public static let realtime = Logger(subsystem: subsystem, category: "realtime")
}
