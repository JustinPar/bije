import BijeKit
import Foundation

/// Fixture data for SwiftUI previews (no server needed).
enum PreviewData {
    static let me = "me"
    static let now = Date()
    /// When the members joined « Famille »: before its messages, so they count in « Qui a lu » and the receipts.
    static let joined = now.addingTimeInterval(-86_400 * 3)

    static let users: [UserDTO] = [
        UserDTO(id: me, displayName: "Justin"),
        UserDTO(id: "lea", displayName: "Léa"),
        UserDTO(id: "tom", displayName: "Tom"),
        UserDTO(id: BotUser.id, displayName: "ia", kind: "bot"),
    ]

    static func message(_ id: String, seq: Int64, author: String, body: String, minutesAgo: Double,
                        kind: String = "text", replyTo: String? = nil, deleted: Bool = false) -> MessageDTO {
        MessageDTO(id: id, conversationId: "famille", seq: seq, authorId: author, kind: kind, body: body,
                   mediaId: kind == "image" ? "media" : nil, replyToId: replyTo, clientId: nil,
                   createdAt: now.addingTimeInterval(-minutesAgo * 60),
                   deletedAt: deleted ? now : nil)
    }

    static let messages: [MessageDTO] = [
        message("m1", seq: 1, author: "lea", body: "Qui vient samedi ?", minutesAgo: 60 * 26),
        message("m2", seq: 2, author: "tom", body: "Moi ! Je ramène le dessert.", minutesAgo: 62),
        message("m3", seq: 3, author: "tom", body: "Et des jeux", minutesAgo: 61),
        message("m4", seq: 4, author: me, body: "Parfait, on dit 12 h ?", minutesAgo: 30, replyTo: "m2"),
        message("m5", seq: 5, author: "lea", body: "", minutesAgo: 20, deleted: true),
        message("m6", seq: 6, author: BotUser.id, body: "Pour samedi : Tom apporte le dessert et des jeux, rendez-vous à 12 h.",
                minutesAgo: 2, replyTo: "m4"),
    ]

    static let snapshot = Snapshot(
        users: users,
        conversations: [
            ConversationDTO(id: "famille", kind: "group", title: "Famille", lastSeq: 18, createdAt: now.addingTimeInterval(-86_400 * 3),
                            ownerUserId: me, newMemberRole: "admin", agentsBlocked: false),
            ConversationDTO(id: "direct-lea", kind: "direct", title: nil, lastSeq: 0, createdAt: now.addingTimeInterval(-3600),
                            agentsBlocked: false),
        ],
        members: [
            MemberDTO(conversationId: "famille", userId: me, role: "admin", joinedAt: joined, lastReadSeq: 4),
            // Nicknames and titles (#261): Léa a title only, Tom the longest nickname, so the bubble header wraps.
            MemberDTO(conversationId: "famille", userId: "lea", role: "admin", joinedAt: joined, lastReadSeq: 18,
                      title: "Maman d'Albert"),
            MemberDTO(conversationId: "famille", userId: "tom", joinedAt: joined, lastReadSeq: 3,
                      nickname: "Le Grand Baron de la Raclette !!", title: "Mec incroyable"),
            MemberDTO(conversationId: "famille", userId: BotUser.id, joinedAt: joined),
            MemberDTO(conversationId: "direct-lea", userId: me, joinedAt: now),
            MemberDTO(conversationId: "direct-lea", userId: "lea", joinedAt: now,
                      mutedUntil: now.addingTimeInterval(86_400)),
        ],
        messages: messages,
        reactions: [
            ReactionDTO(messageId: "m2", userId: me, emoji: "👍", createdAt: now),
            ReactionDTO(messageId: "m2", userId: "lea", emoji: "👍", createdAt: now),
            ReactionDTO(messageId: "m6", userId: "lea", emoji: "🙏", createdAt: now),
        ])

    /// « Bière » the day after `now` from 20 h to 23 h (I organize it), « Les 30 ans de Rob » the next Saturday at 21 h (invited, no
    /// answer), and « Pétanque aux Buttes » nine days before, cancelled.
    static func bijoux(now: Date = PreviewData.now) -> [BijouDTO] {
        let calendar = Calendar.current
        func at(_ hour: Int, _ day: Date) -> Date {
            calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let saturday = calendar.nextDate(after: calendar.startOfDay(for: now), matching: DateComponents(weekday: 7),
                                         matchingPolicy: .nextTime)!
        let lastWeek = calendar.date(byAdding: .day, value: -9, to: now)!
        return [
            BijouDTO(id: "beer", conversationId: "bijou-beer", ownerId: me, organizerIds: [me], title: "Bière",
                     location: "Le Baron", startsAt: at(20, tomorrow), endsAt: at(23, tomorrow), visibility: .private_,
                     counts: BijouCounts(going: 2, maybe: 0, invited: 1),
                     responses: [BijouResponseDTO(userId: me, status: .going),
                                 BijouResponseDTO(userId: "tom", status: .going, invitedBy: me),
                                 BijouResponseDTO(userId: "lea", status: .invited, invitedBy: me)],
                     myStatus: .going, createdAt: lastWeek, updatedAt: lastWeek),
            BijouDTO(id: "rob", conversationId: "bijou-rob", ownerId: "lea", organizerIds: ["lea"],
                     title: "Les 30 ans de Rob", description: "On fête les 30 ans de Rob, ramène ta bonne humeur.",
                     location: "Chez Rob", startsAt: at(21, saturday), endsAt: at(21, saturday).addingTimeInterval(5 * 3600),
                     visibility: .private_, guestsCanInvite: true, counts: BijouCounts(going: 8, maybe: 3, invited: 5),
                     responses: [BijouResponseDTO(userId: "lea", status: .going),
                                 BijouResponseDTO(userId: "tom", status: .maybe, invitedBy: "lea"),
                                 BijouResponseDTO(userId: me, status: .invited, invitedBy: "lea")],
                     myStatus: .invited, createdAt: lastWeek, updatedAt: lastWeek),
            BijouDTO(id: "petanque", conversationId: "bijou-petanque", ownerId: me, organizerIds: [me],
                     title: "Pétanque aux Buttes", startsAt: at(15, lastWeek), visibility: .private_,
                     cancelledAt: calendar.date(byAdding: .day, value: -1, to: lastWeek),
                     counts: BijouCounts(going: 1, maybe: 0, invited: 2),
                     responses: [BijouResponseDTO(userId: me, status: .going)],
                     myStatus: .going, createdAt: calendar.date(byAdding: .day, value: -5, to: lastWeek)!,
                     updatedAt: lastWeek),
        ]
    }

    /// An in-memory store holding `snapshot`.
    static func store() -> Store {
        let store = try! Store.inMemory()
        try! store.applySnapshot(snapshot, cursor: 1)
        try! store.setMeta(.meUserId, me)
        return store
    }

    static var rows: [MessageRow] {
        try! store().reader.read { db in
            try Queries.messagePage(db, conversationId: "famille", me: me, limit: 50)
        }.reversed()
    }

    static var positions: [BubblePosition] {
        let chronological = rows
        return MessageLayout.positions(newestFirst: chronological.reversed().map {
            MessageLayout.Item(authorId: $0.message.authorId, date: $0.message.createdAt)
        }).reversed()
    }

    /// A LiveSession on the preview store that never reaches a server (no token, never started).
    @MainActor static func session() -> LiveSession {
        let tokens = InMemoryTokenStore()
        let url = URL(string: "http://localhost:8080")!
        return LiveSession(me: me, serverURL: url, store: store(),
                           api: HTTPAPIClient(baseURL: url, tokens: tokens), tokens: tokens,
                           socket: WebSocketClient(url: AppConfig.webSocketURL(for: url), tokens: tokens),
                           connectivity: ConnectivityMonitor())
    }

    @MainActor static func controller() -> SessionController {
        SessionController(store: store(), tokens: InMemoryTokenStore(), dependencies: .live)
    }

    /// The account manager on the preview store: one account, restored, inactive (no socket).
    @MainActor static func accounts() -> AccountManager {
        let store = store()
        try! store.setMeta(.serverURL, "http://preview.invalid")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(UUID().uuidString)")
        let manager = AccountManager(accountsStore: AccountsStore(directory: directory), dependencies: .live,
                                     openStore: { _ in store }, makeTokens: { _ in InMemoryTokenStore("preview") })
        manager.appIsActive = false
        manager.restore()
        return manager
    }

    /// A controller restored on the preview store. Its server does not exist (`.invalid`), so the
    /// first sync fails and the offline banner shows; inactive, so no socket is opened.
    @MainActor static func signedInController() -> SessionController {
        let store = store()
        try! store.setMeta(.serverURL, "http://preview.invalid")
        let controller = SessionController(store: store, tokens: InMemoryTokenStore("preview"), dependencies: .live)
        controller.appIsActive = false
        controller.restore()
        return controller
    }
}
