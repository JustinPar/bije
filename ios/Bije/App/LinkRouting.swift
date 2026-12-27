import BijeKit
import Foundation

/// A link of one of my servers opened in the app, the same on the iPhone and the Mac: from another app (universal link,
/// a Bijou's link in Calendrier) or touched in Bije itself. Its screen opens like a notification's, in the account of
/// that server. An invitation link goes to the account of its server (« Tu as déjà un compte sur … »), or to
/// « Rejoindre » for a server where I have none (multi-server spec).
enum LinkRouting {
    /// Opens the screen of `url` and returns true; any other link, or no session (or no store, #287), returns false
    /// (the browser takes it). Called by SwiftUI on the main thread.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        MainActor.assumeIsolated {
            guard let services = AppServices.current, !services.accounts.lives.isEmpty else { return false }
            if InviteCode.parse(url.absoluteString) != nil, let server = InviteCode.serverURL(url.absoluteString) {
                openInvite(url.absoluteString, server: server, in: services)
                return true
            }
            for (account, live) in services.accounts.lives {
                guard let link = AppLink(url: url, server: live.serverURL) else { continue }
                services.navigator.pendingAccountId = account.id
                switch link {
                case .bijou(let bijouId):
                    services.navigator.section = .bijoux
                    services.navigator.pendingBijouId = bijouId
                }
                return true
            }
            return false
        }
    }

    /// A server I already have an account on: its filter, and « Tu as déjà un compte sur … ». Else « Rejoindre »
    /// (8 accounts already: the sheet says so).
    @MainActor
    static func openInvite(_ link: String, server: URL, in services: AppServices) {
        if let account = services.accounts.account(forServerURL: server) {
            if services.accounts.hasSeveralAccounts { services.accounts.filter = .account(account.id) }
            services.navigator.section = .conversations
            services.navigator.alreadyMember = account.serverName
        } else {
            services.navigator.pendingJoin = PendingJoin(link: link, serverURL: server)
        }
    }
}
