import Foundation

/// No server is built in (#5): the manual tests type theirs in « Adresse du serveur », the server on this Mac unless
/// `TEST_RUNNER_BIJE_UITEST_SERVER` names another. A full invite link names its own server, which then fills the field.
enum UITestServer {
    static var address: String {
        ProcessInfo.processInfo.environment["BIJE_UITEST_SERVER"] ?? "http://localhost:8080"
    }
}
