import BijeKit
import Foundation
import UserNotifications

/// The notification extension (iPhone and Mac): a notification sent through the push relay (#13) arrives sealed for
/// this device's key of the account (`key_id`, `p`); it is opened here, and the real title and text replace the
/// relay's « Nouveau message ». With two accounts or more the title starts with the server's short name
/// (« Asso · Léa »). The icon's badge is the sum of every account's unread messages (`BadgeLedger`, left by the app
/// in the App Group). The account is the key's alone (multi-server rule 3): an unknown key, or a box naming another
/// server, shows nothing; a box of a known key that does not open shows « Nouveau message sur Bije ». The local
/// `account_id` is written in the notification: a tap opens that account.
final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var attempt: UNMutableNotificationContent?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        self.contentHandler = contentHandler
        attempt = content
        let shown = Self.prepare(content)
        self.contentHandler = nil
        // Nothing to show: an empty content (no title, no text) is not displayed.
        contentHandler(shown ? content : UNNotificationContent())
    }

    /// iOS gives about 30 s: whatever is ready goes, never the relay's own text alone.
    override func serviceExtensionTimeWillExpire() {
        guard let contentHandler, let attempt else { return }
        self.contentHandler = nil
        if attempt.userInfo["p"] != nil {
            attempt.title = RelayedPush.fallbackTitle
            attempt.body = RelayedPush.fallbackBody
            attempt.userInfo = attempt.userInfo.filter { ($0.key as? String) != "p" }
        }
        contentHandler(attempt)
    }

    // MARK: Content

    static var container: URL? { ShareTargets.containerURL }

    static var ledgerURL: URL? {
        container?.appendingPathComponent(BadgeLedger.fileName, isDirectory: false)
    }

    /// Fills `content`; false when nothing may be shown.
    static func prepare(_ content: UNMutableNotificationContent) -> Bool {
        let userInfo = content.userInfo
        let accounts = container.flatMap { AccountsStore(directory: $0).load() } ?? AccountList()
        let keyId = userInfo["key_id"] as? String
        let sealed = userInfo["p"] as? String
        guard keyId != nil || sealed != nil else {
            return prepareDirect(content, accounts: accounts)
        }
        let keys = KeychainPushKeyStore(accessGroup: Bundle.main.object(forInfoDictionaryKey: "BijeKeychainGroup") as? String)
        var info = userInfo.filter { ($0.key as? String) != "p" }
        switch RelayedPush.open(keyId: keyId, sealed: sealed, accounts: accounts, secretKey: { keys.secretKey(keyId: $0) }) {
        case .unknownKey, .wrongServer:
            return false
        case .unopened(let account):
            guard account.notificationsEnabled else { return false }
            content.title = RelayedPush.fallbackTitle
            content.body = RelayedPush.fallbackBody
            info[RelayedPush.accountIdKey] = account.id
            info["server"] = account.serverURL.absoluteString
            content.userInfo = info
            return true
        case .opened(let opened):
            let account = opened.account
            guard account.notificationsEnabled else { return false }
            let payload = opened.payload
            content.title = RelayedPush.title(payload.title ?? RelayedPush.fallbackTitle, shortName: account.shortName,
                                              accountCount: accounts.accounts.count)
            content.body = payload.body ?? RelayedPush.fallbackBody
            if let thread = payload.threadId ?? payload.conversationId { content.threadIdentifier = thread }
            // What a tap reads (`PushTarget`, the account by `account_id`, `seq` for the read ones), without the box.
            for (key, value) in payload.userInfo { info[key] = value }
            info[RelayedPush.accountIdKey] = account.id
            content.userInfo = info
            if payload.kind == "message", let conversationId = payload.conversationId, payload.messageId != nil {
                content.badge = NSNumber(value: countBadge(accountId: account.id, conversationId: conversationId,
                                                           seq: payload.seq))
            }
            return true
        }
    }

    /// A push sent directly (a server without the relay, or an older one, rule 4): its account by its `server`, else by
    /// the conversation (the badge's ledger knows each account's conversations), else the only account. Its text as it
    /// came, with the server's short name before the title with several accounts, and the badge's sum. Without an
    /// account found it shows as it came (a tap opens the app).
    static func prepareDirect(_ content: UNMutableNotificationContent, accounts: AccountList) -> Bool {
        let ledger = ledgerURL.map(BadgeLedger.read(from:)) ?? BadgeLedger()
        let conversationId = content.userInfo["conversation_id"] as? String
        guard let account = RelayedPush.directAccount(
            server: content.userInfo["server"] as? String, conversationId: conversationId, accounts: accounts,
            holds: { account, conversation in ledger.accounts[account.id]?.lastSeqs[conversation] != nil }) else {
            return true
        }
        guard account.notificationsEnabled else { return false }
        var info = content.userInfo
        info[RelayedPush.accountIdKey] = account.id
        content.userInfo = info
        if !content.title.isEmpty {
            content.title = RelayedPush.title(content.title, shortName: account.shortName,
                                              accountCount: accounts.accounts.count)
        }
        if let conversationId, content.userInfo["message_id"] != nil {
            let seq = (content.userInfo["seq"] as? NSNumber)?.int64Value
            content.badge = NSNumber(value: countBadge(accountId: account.id, conversationId: conversationId, seq: seq))
        }
        return true
    }

    /// The message joins its account's count (once), and the badge is the sum of the accounts.
    static func countBadge(accountId: String, conversationId: String, seq: Int64?) -> Int {
        guard let url = ledgerURL else { return 0 }
        var ledger = BadgeLedger.read(from: url)
        if ledger.countMessage(accountId: accountId, conversationId: conversationId, seq: seq) { ledger.write(to: url) }
        return ledger.total
    }
}
