import BijeKit
import Foundation
import UserNotifications

/// The notification extension (iPhone and Mac): a notification sent through the push relay (#13) arrives sealed for
/// this device's key of the account (`key_id`, `p`); it is opened here, and the real title and text replace the
/// relay's « Nouveau message ». With two accounts or more the title starts with the server's short name
/// (« Asso · Léa »). The icon's badge is the sum of every account's unread messages (`BadgeLedger`, left by the app
/// in the App Group). A box that does not open shows « Nouveau message sur Bije ».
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
        Self.prepare(content)
        self.contentHandler = nil
        contentHandler(content)
    }

    /// iOS gives about 30 s: whatever is ready goes, never the relay's own text alone.
    override func serviceExtensionTimeWillExpire() {
        guard let contentHandler, let attempt else { return }
        self.contentHandler = nil
        if attempt.userInfo["p"] != nil {
            attempt.title = RelayedPush.fallbackTitle
            attempt.body = RelayedPush.fallbackBody
        }
        contentHandler(attempt)
    }

    // MARK: Content

    static var container: URL? { ShareTargets.containerURL }

    static func prepare(_ content: UNMutableNotificationContent) {
        let userInfo = content.userInfo
        let accounts = container.flatMap { AccountsStore(directory: $0).load() } ?? AccountList()
        let keyId = userInfo["key_id"] as? String
        let sealed = userInfo["p"] as? String
        guard keyId != nil || sealed != nil else {
            prepareDirect(content, accounts: accounts)
            return
        }
        let keys = KeychainPushKeyStore(accessGroup: Bundle.main.object(forInfoDictionaryKey: "BijeKeychainGroup") as? String)
        guard let opened = RelayedPush.open(keyId: keyId, sealed: sealed, accounts: accounts,
                                            secretKey: { keys.secretKey(keyId: $0) }) else {
            content.title = RelayedPush.fallbackTitle
            content.body = RelayedPush.fallbackBody
            content.userInfo = userInfo.filter { ($0.key as? String) != "p" }
            return
        }
        let payload = opened.payload
        content.title = RelayedPush.title(payload.title ?? RelayedPush.fallbackTitle, shortName: opened.account.shortName,
                                          accountCount: accounts.accounts.count)
        content.body = payload.body ?? RelayedPush.fallbackBody
        if let thread = payload.threadId ?? payload.conversationId { content.threadIdentifier = thread }
        // What a tap reads (`PushTarget`, the account by `server`, `seq` for the read ones), without the sealed box.
        var info = userInfo.filter { ($0.key as? String) != "p" }
        for (key, value) in payload.userInfo { info[key] = value }
        if info["server"] == nil { info["server"] = opened.account.serverURL.absoluteString }
        content.userInfo = info
        if payload.kind == "message", let conversationId = payload.conversationId, payload.messageId != nil {
            content.badge = NSNumber(value: countBadge(accountId: opened.account.id, conversationId: conversationId,
                                                       seq: payload.seq))
        }
    }

    /// A push sent directly (a server without the relay, or one that does not know this device's key): its text as it
    /// came, with the server's short name before the title with several accounts, and the badge's sum.
    static func prepareDirect(_ content: UNMutableNotificationContent, accounts: AccountList) {
        guard let server = content.userInfo["server"] as? String, let account = accounts.account(forServer: server) else {
            return
        }
        if !content.title.isEmpty {
            content.title = RelayedPush.title(content.title, shortName: account.shortName,
                                              accountCount: accounts.accounts.count)
        }
        if let conversationId = content.userInfo["conversation_id"] as? String, content.userInfo["message_id"] != nil {
            let seq = (content.userInfo["seq"] as? NSNumber)?.int64Value
            content.badge = NSNumber(value: countBadge(accountId: account.id, conversationId: conversationId, seq: seq))
        }
    }

    /// The message joins its account's count (once), and the badge is the sum of the accounts.
    static func countBadge(accountId: String, conversationId: String, seq: Int64?) -> Int {
        guard let url = container?.appendingPathComponent(BadgeLedger.fileName, isDirectory: false) else { return 0 }
        var ledger = BadgeLedger.read(from: url)
        if ledger.countMessage(accountId: accountId, conversationId: conversationId, seq: seq) { ledger.write(to: url) }
        return ledger.total
    }
}
