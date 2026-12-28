#if DEBUG
#if os(macOS)
import AppKit
#endif
import BijeKit
import GRDB
import Foundation
import ImageIO
import Observation
import SwiftUI

/// Launch arguments for UI tests, compiled into Debug builds only.
///   -BijeUITestFixtures: signed in on an in-memory store holding `PreviewData` (no server; every
///     sync and send fails, so the outbox keeps what was sent, with its conversation id).
///   -BijeUITestStyled (with fixtures): Léa has the yellow rounded message style.
///   -BijeUITestStyledMe (with fixtures): I have the green serif message style.
///   -BijeUITestMentions (with fixtures): « Marie Claire » joins « Famille »; two messages mention her and me.
///   -BijeUITestBacklog (with fixtures): « Famille » gets 30 more messages after my read position.
///   -BijeUITestMarkdown (with fixtures): « Famille » ends with two messages using every Markdown construct.
///   -BijeUITestNotificationTap <id> -BijeUITestNotificationDelay <seconds>: after that delay, does
///     what a notification tap does (`AppDelegate.userNotificationCenter(_:didReceive:)`).
///   -BijeUITestVoice (with fixtures): « Famille » ends with three voice messages: Léa's transcribed,
///     Tom's long one summarised, mine whose transcription failed.
///   -BijeUITestPhoto (with fixtures): « Famille » ends with a photo from Tom.
///   -BijeUITestFile (with fixtures): « Famille » ends with two files: Tom's PDF with a caption, and my
///     spreadsheet without one.
///   -BijeUITestPolls (with fixtures): « Famille » ends with three polls: Léa's, open, where I voted and may add an
///     answer; mine, with several choices; Tom's, anonymous and closed. A vote is written straight to the store.
///   -BijeUITestAvatars (with fixtures): Léa and the « Famille » group have a profile photo (never
///     loaded: no server), Tom keeps his initials.
///   -BijeUITestCamera YES|NO: the « + » menu offers « Prendre une photo » as if the device had a camera,
///     or not, whatever the simulator reports.
///   -BijeUITestCaptureLinks: a link tapped in a conversation is not opened; its URL is shown in a
///     label (`uitest.openedURL`) instead.
///   -BijeUITestManyReactions (with fixtures): Tom's « Et des jeux » carries six different emojis, the
///     last one (🔥) from Marc, who has left « Famille ».
///   -BijeUITestQuickReactions (with fixtures): my general quick-reaction list holds the 8 emojis of
///     `quickReactionsFixture` (the most the long-press bar shows next to « + »).
///   -BijeUITestSystemAccount (with fixtures): the system account « bije_app » (#213), not a member,
///     posts the last message of « Famille ».
///   -BijeUITestKing (with fixtures): Léa is the king of « Famille ».
///   -BijeUITestCrowd (with fixtures): ten more people join « Famille », whose member list no longer
///     fits the header on one line.
///   -BijeUITestStats (with fixtures): the leaderboard and « Mes stats » answer from fixtures (Léa 5, Tom 2).
///   -BijeUITestPublicGroups (with fixtures): « Famille » is a public group, and « Groupes publics » answers
///     from `publicGroupsFixture` (« Voisins », new, then « Club lecture », without any message, and « Famille »,
///     which I am in). The « Groupes publics » button shows its dot until the list has loaded
///     (`publicGroupsDot`). Joining needs the server.
///   -BijeUITestGifs (with fixtures): the GIF picker answers from `gifLoader`: two trends, « chat » one GIF,
///     « panne » a network error, anything else nothing.
///   -BijeUITestBijoux (with fixtures): the Bijoux's clock is pinned to `bijouxNow` (Tuesday 20 October 2026,
///     10 h), and three Bijoux are cached (`PreviewData.bijoux`): « Bière » the next day, which I organize (its
///     discussion is in the list), « Les 30 ans de Rob » on Saturday 24, where I am invited without an answer, and a
///     past cancelled one. The Bijou routes answer from memory (`UITestBijouxAPI`).
///     « Famille » ends with two cards: Léa's « Les 30 ans de Rob », and a private Bijou Tom shared that I do not see
///     (« 🔒 Sur invitation »); my « Qui est chaud ? » suggestion « Bière demain soir » waits above its composer.
///     An older group, « Copains du lycée » (Léa, Gabou, Rom1 and me), offers its people to a Bijou's guests (#248).
///   -BijeUITestBijouGone <id> (with -BijeUITestBijoux): that Bijou answers 404, as once I am no longer invited.
///   -BijeUITestNotificationBijou <id>: 2 seconds after launch, a tap on a Bijou notification (APNs: `bijou_id`).
///   -BijeUITestSection conversations|bijoux|settings: the tab (iPhone) or sidebar (Mac) shown at launch; on the Mac
///     « settings » opens the settings sheet.
///   -BijeUITestOpenBijou <id>: that Bijou opens at launch, as after a notification tap.
///   -BijeUITestSnapshot <path> (Mac): 5 seconds after launch, the window is drawn into that PNG file (a picture
///     without screen recording rights nor a driven mouse), on white and without an alpha channel.
///   -BijeUITestSnapshotDelay <seconds> (Mac): that delay instead of 5 seconds.
///   -BijeUITestSnapshotScale <scale> (Mac): pixels per point of the snapshot (2 for a Retina picture), the window's own
///     scale otherwise.
///   -BijeUITestWindowSize <width>x<height> (Mac): once shown, the window takes that size in points (frame, title bar
///     included), e.g. 1440x900 for the App Store's 16:10.
///   -BijeUITestAppStore (with fixtures): the look of the App Store screenshots: never offline (failed requests do not
///     reach the banner, the socket stays silent), every photo shows a drawn picture (`fixturePicture`), the Mac in
///     light mode.
///   -BijeUITestCommands (with fixtures): the « / » menu offers `commandsFixture` (the server's list of #267).
///   -BijeUITestOpenConversation <id>: that conversation opens once the session has started.
///   -BijeUITestDraft <text> (with fixtures): the composer of the first conversation opened starts with that text.
///   -BijeUITestTermsPending (with fixtures): my settings say I have not accepted the terms, so the blocking
///     « Bienvenue sur Bije » sheet shows at launch; « J'accepte et je continue » fails (no server) and shows its error.
///   With fixtures, a change to my own quick-reaction lists is written straight to the store.
///   With fixtures, the server has settings (the switches show), at their defaults unless said
///     otherwise above (others' styles hidden, no choice for any conversation); a change, general or
///     for one conversation (others' styles, « Enregistrer les photos reçues »), is written straight to the store.
///   With fixtures, the bubble's accessibility value says « uitest.styled » when it is drawn with a
///     custom style (unless it is flashed as « Message cité »).
///   With fixtures, a reaction toggled in a conversation is written straight to the store (as the
///     sync after a successful request would).
enum UITestHooks {
    static var usesFixtures: Bool { ProcessInfo.processInfo.arguments.contains("-BijeUITestFixtures") }
    static var bijouxFixtures: Bool { ProcessInfo.processInfo.arguments.contains("-BijeUITestBijoux") }
    /// A Tuesday: tomorrow and Saturday are both « Cette semaine ».
    static let bijouxNow: Date = {
        var c = DateComponents(year: 2026, month: 10, day: 20, hour: 10)
        c.calendar = Calendar.current
        return c.date!
    }()
    static var gifFixtures: Bool { ProcessInfo.processInfo.arguments.contains("-BijeUITestGifs") }
    static let gifLoader: GifLoader = { query, _ in
        switch query {
        case "":
            return GifPage(items: [GifItem(id: "trend-1", title: "Bravo", width: 200, height: 200),
                                   GifItem(id: "trend-2", title: "", width: 220, height: 124)], hasNext: false)
        case "chat":
            return GifPage(items: [GifItem(id: "chat-1", title: "Chat qui danse", width: 220, height: 124)], hasNext: false)
        case "panne":
            throw URLError(.notConnectedToInternet)
        default:
            return GifPage(items: [], hasNext: false)
        }
    }
    static var appStoreLook: Bool { ProcessInfo.processInfo.arguments.contains("-BijeUITestAppStore") }
    static var statsFixtures: Bool { ProcessInfo.processInfo.arguments.contains("-BijeUITestStats") }
    static var publicGroupsFixtures: Bool { ProcessInfo.processInfo.arguments.contains("-BijeUITestPublicGroups") }
    static var termsPendingFixture: Bool { ProcessInfo.processInfo.arguments.contains("-BijeUITestTermsPending") }
    /// In the server's order: the new groups first, then by name.
    static let publicGroupsFixture = [
        PublicConversationDTO(id: "voisins", title: "Voisins", description: "Entraide et apéros de l'immeuble, "
                              + "le planning des plantes à arroser pendant les vacances et les colis à récupérer.",
                              memberCount: 0, isMember: false, isNew: true,
                              lastMessageAt: PreviewData.now.addingTimeInterval(-86_400), messagesPerMonth: 4,
                              activity: [0, 1, 0, 2, 0, 0, 1, 3]),
        PublicConversationDTO(id: "club", title: "Club lecture", memberCount: 1, isMember: false,
                              messagesPerMonth: 0, activity: [0, 0, 0, 0, 0, 0, 0, 0]),
        PublicConversationDTO(id: "famille", title: "Famille", description: "Les nouvelles de la famille",
                              memberCount: 3, isMember: true, lastMessageAt: PreviewData.now.addingTimeInterval(-3 * 86_400),
                              messagesPerMonth: 45, activity: [2, 5, 9, 4, 12, 8, 6, 10]),
    ]
    /// See `-BijeUITestPublicGroups`: what the session would read from the server (a group is new).
    @MainActor static let publicGroupsDot = FixtureDot(isShown: publicGroupsFixtures && publicGroupsFixture.contains(where: \.isNew))
    static let leaderboardFixture = LeaderboardResponse(
        since: PreviewData.joined,
        entries: [LeaderboardEntry(userId: "lea", score: 5), LeaderboardEntry(userId: "tom", score: 2)],
        kingUserId: "lea")
    /// « Mes stats » of the fixtures: the week has a previous period, « Depuis le début » has none.
    static func myStatsFixture(_ period: StatsPeriod) -> MyStatsResponse {
        MyStatsResponse(
            period: period.rawValue, received: 12, given: 5,
            receivedPrevious: period == .all ? nil : 8, givenPrevious: period == .all ? nil : 6,
            fans: [PersonCount(userId: "lea", count: 7), PersonCount(userId: "tom", count: 5)],
            favorites: [PersonCount(userId: "tom", count: 3)],
            topReceivedEmoji: "😂", topGivenEmoji: "❤️",
            starMessage: StarMessage(messageId: "m-star", conversationId: "famille", count: 6,
                                     body: "Pour samedi, qui ramène le gâteau ?", kind: "text"),
            crowns: ["famille"])
    }
    /// See `-BijeUITestCommands`: `GET /commands` as the server answers it.
    static let commandsFixture = [
        SlashCommand(name: "qui", usage: "[question]", description: "Tire quelqu'un au sort dans la conversation",
                     kind: "server"),
        SlashCommand(name: "rappel", usage: "<quand> <texte>",
                     description: "Rappel pour la conversation", kind: "server",
                     aliases: ["remind"]),
        SlashCommand(name: "rappelperso", usage: "<quand> <texte>", description: "Rappel pour toi seul", kind: "app"),
        SlashCommand(name: "rappelatous", usage: "<quand> <texte>",
                     description: "Fait revenir ce message dans la conversation, ta demande visible de tous",
                     kind: "server"),
        SlashCommand(name: "traduire", usage: "<langue> [texte]", description: "Traduit ton message, ou le message cité",
                     kind: "server", aliases: ["translate"]),
        SlashCommand(name: "reecrire", usage: "<langue> <texte>",
                     description: "Écrit ton message dans une autre langue, sans marque", kind: "server",
                     aliases: ["réécrire", "rewrite"]),
        SlashCommand(name: "sondage", usage: "[question]", description: "Crée un sondage", kind: "app"),
        SlashCommand(name: "bijou", usage: "[titre]", description: "Crée un Bijou", kind: "app"),
    ]
    /// See `-BijeUITestDraft`: taken once.
    @MainActor static var draftFixture: String? = usesFixtures ? UserDefaults.standard.string(forKey: "BijeUITestDraft") : nil
    static var cameraAvailability: Bool? {
        UserDefaults.standard.object(forKey: "BijeUITestCamera") == nil ? nil : UserDefaults.standard.bool(forKey: "BijeUITestCamera")
    }

    static func fixtureStore() -> Store {
        let store: Store
        let arguments = ProcessInfo.processInfo.arguments
        if ["-BijeUITestMarkdown", "-BijeUITestStyled", "-BijeUITestStyledMe", "-BijeUITestMentions", "-BijeUITestPhoto", "-BijeUITestVoice",
         "-BijeUITestFile", "-BijeUITestAvatars", "-BijeUITestManyReactions", "-BijeUITestKing", "-BijeUITestCrowd",
         "-BijeUITestBacklog", "-BijeUITestPublicGroups", "-BijeUITestSystemAccount", "-BijeUITestBijoux",
         "-BijeUITestPolls"]
            .contains(where: arguments.contains) {
            var snapshot = PreviewData.snapshot
            if arguments.contains("-BijeUITestBijoux") {
                // The discussion of « Bière », which I organize (the others' are not mine yet).
                snapshot.conversations.append(ConversationDTO(id: "bijou-beer", kind: "group", title: "Bière", lastSeq: 0,
                                                              createdAt: PreviewData.joined, ownerUserId: PreviewData.me,
                                                              newMemberRole: "member", bijouId: "beer"))
                snapshot.members += [MemberDTO(conversationId: "bijou-beer", userId: PreviewData.me, role: "admin",
                                               joinedAt: PreviewData.joined),
                                     MemberDTO(conversationId: "bijou-beer", userId: "tom", joinedAt: PreviewData.joined)]
                snapshot.messages += bijouCardMessages
                snapshot.users += [UserDTO(id: "gabou", displayName: "Gabou"), UserDTO(id: "rom1", displayName: "Rom1")]
                snapshot.conversations.append(ConversationDTO(id: "copains", kind: "group", title: "Copains du lycée",
                                                              lastSeq: 0, createdAt: PreviewData.joined.addingTimeInterval(-86_400)))
                snapshot.members += [PreviewData.me, "lea", "gabou", "rom1"].map {
                    MemberDTO(conversationId: "copains", userId: $0, joinedAt: PreviewData.joined)
                }
            }
            if arguments.contains("-BijeUITestPublicGroups") {
                snapshot.conversations = snapshot.conversations.map { conversation in
                    var conversation = conversation
                    if conversation.id == "famille" { conversation.visibility = GroupVisibility.public }
                    return conversation
                }
            }
            if arguments.contains("-BijeUITestKing") {
                snapshot.conversations = snapshot.conversations.map { conversation in
                    var conversation = conversation
                    if conversation.id == "famille" { conversation.kingUserId = "lea" }
                    return conversation
                }
            }
            if arguments.contains("-BijeUITestMentions") {
                snapshot.users.append(UserDTO(id: "marie", displayName: "Marie Claire"))
                snapshot.members.append(MemberDTO(conversationId: "famille", userId: "marie", joinedAt: PreviewData.joined))
                snapshot.messages += mentionMessages
            }
            if arguments.contains("-BijeUITestCrowd") {
                let names = ["Gerard", "Guillim", "Justin", "Rob", "Rom1", "Straussette", "Tinte", "Tony Estanguy",
                             "Anne-Sophie", "Bertrand"]
                for (index, name) in names.enumerated() {
                    snapshot.users.append(UserDTO(id: "crowd\(index)", displayName: name))
                    snapshot.members.append(MemberDTO(conversationId: "famille", userId: "crowd\(index)", joinedAt: PreviewData.joined))
                }
            }
            if arguments.contains("-BijeUITestSystemAccount") {
                snapshot.users.append(UserDTO(id: "00000000-0000-4000-8000-000000000100", displayName: "bije_app", kind: "system"))
                snapshot.messages.append(PreviewData.message("sys1", seq: 7, author: "00000000-0000-4000-8000-000000000100",
                                                             body: "Espace disque du serveur : 91 % utilisés.", minutesAgo: 1))
            }
            if arguments.contains("-BijeUITestMarkdown") { snapshot.messages += markdownMessages }
            if arguments.contains("-BijeUITestVoice") { snapshot.messages += voiceMessages }
            if arguments.contains("-BijeUITestFile") { snapshot.messages += fileMessages }
            if arguments.contains("-BijeUITestPolls") { snapshot.messages += pollMessages }
            if arguments.contains("-BijeUITestBacklog") {
                // 30 more messages from Léa and Tom after my read position (4): 32 unread from others.
                snapshot.messages += (1...30).map { n in
                    PreviewData.message("b\(n)", seq: Int64(6 + n), author: n.isMultiple(of: 2) ? "tom" : "lea",
                                        body: "Backlog \(n)", minutesAgo: Double(31 - n) / 10)
                }
                snapshot.conversations = snapshot.conversations.map { conversation in
                    var conversation = conversation
                    if conversation.id == "famille" { conversation.lastSeq = 36 }
                    return conversation
                }
            }
            if arguments.contains("-BijeUITestPhoto") {
                snapshot.messages.append(PreviewData.message("ph1", seq: 9, author: "tom", body: "", minutesAgo: 0.2,
                                                             kind: "image"))
            }
            if arguments.contains("-BijeUITestManyReactions") {
                // Marc is a known user but no longer a member.
                snapshot.users.append(UserDTO(id: "marc", displayName: "Marc"))
                let reactors = [("👍", "lea"), ("❤️", "tom"), ("😂", "lea"), ("🎉", "tom"), ("🙏", "lea"), ("🔥", "marc")]
                snapshot.reactions += reactors.enumerated().map { index, pair in
                    ReactionDTO(messageId: "m3", userId: pair.1, emoji: pair.0,
                                createdAt: PreviewData.now.addingTimeInterval(Double(index)))
                }
            }
            if arguments.contains("-BijeUITestAvatars") {
                snapshot.users = snapshot.users.map { user in
                    var user = user
                    if user.id == "lea" { user.avatarMediaId = "avatar-lea" }
                    return user
                }
                snapshot.conversations = snapshot.conversations.map { conversation in
                    var conversation = conversation
                    if conversation.id == "famille" { conversation.avatarMediaId = "avatar-famille" }
                    return conversation
                }
            }
            if arguments.contains("-BijeUITestStyled") {
                snapshot.users = snapshot.users.map { user in
                    var user = user
                    if user.id == "lea" { (user.bubbleColor, user.textColor, user.font) = ("#FFD60A", "#1C1C1E", "rounded") }
                    return user
                }
            }
            if arguments.contains("-BijeUITestStyledMe") {
                snapshot.users = snapshot.users.map { user in
                    var user = user
                    if user.id == PreviewData.me { (user.bubbleColor, user.textColor, user.font) = ("#34C759", "#000000", "serif") }
                    return user
                }
            }
            if appStoreLook { appStoreDressing(&snapshot) }
            store = try! Store.inMemory()
            try! store.applySnapshot(snapshot, cursor: 1)
            try! store.setMeta(.meUserId, PreviewData.me)
        } else {
            store = PreviewData.store()
        }
        try? store.setMeta(.serverURL, "http://preview.invalid")
        if arguments.contains("-BijeUITestQuickReactions") {
            try! store.replaceQuickReactionPrefs(QuickReactionsResponse(global: quickReactionsFixture))
        }
        try! store.replaceSettings(SettingsDTO(termsAccepted: !termsPendingFixture))
        if bijouxFixtures { try! store.save(bijoux: PreviewData.bijoux(now: bijouxNow)) }
        return store
    }

    /// See `-BijeUITestAppStore`: the fixtures as an App Store screenshot shows them: a neutral name for me, no deleted
    /// nor failed message, and a last message in every conversation of the list.
    private static func appStoreDressing(_ snapshot: inout Snapshot) {
        snapshot.users = snapshot.users.map { user in
            var user = user
            if user.id == PreviewData.me { user.displayName = "Camille" }
            return user
        }
        snapshot.messages = snapshot.messages.compactMap { message in
            if message.id == "v3" { return nil }
            guard message.id == "m5" else { return message }
            return PreviewData.message("m5", seq: 5, author: "lea", body: "Top ! J'apporte le fromage 🧀", minutesAgo: 20)
        }
        func line(_ id: String, in conversation: String, seq: Int64, author: String, body: String,
                  minutesAgo: Double) -> MessageDTO {
            MessageDTO(id: id, conversationId: conversation, seq: seq, authorId: author, kind: "text", body: body,
                       createdAt: PreviewData.now.addingTimeInterval(-minutesAgo * 60))
        }
        let lines: [String: [MessageDTO]] = [
            "direct-lea": [line("dl1", in: "direct-lea", seq: 1, author: "lea", body: "Tu as les clés de la maison ?", minutesAgo: 50),
                           line("dl2", in: "direct-lea", seq: 2, author: PreviewData.me, body: "Oui, je te les passe ce soir 😊",
                                minutesAgo: 45)],
            "bijou-beer": [line("bb1", in: "bijou-beer", seq: 1, author: "tom", body: "Je réserve une table en terrasse 🍻",
                                minutesAgo: 90)],
            "copains": [line("cp1", in: "copains", seq: 1, author: "gabou", body: "Photos de la soirée dans l'album !",
                             minutesAgo: 60 * 5),
                        line("cp2", in: "copains", seq: 2, author: "rom1", body: "Trop bien, on remet ça quand ?",
                             minutesAgo: 60 * 4)],
        ]
        let present = Set(snapshot.conversations.map(\.id))
        for (conversation, messages) in lines where present.contains(conversation) {
            snapshot.messages += messages
            let last = Int64(messages.count)
            snapshot.conversations = snapshot.conversations.map { item in
                var item = item
                if item.id == conversation { item.lastSeq = max(item.lastSeq, last) }
                return item
            }
            // Read, except « Copains du lycée »: two new messages.
            let read = conversation == "copains" ? 0 : last
            snapshot.members = snapshot.members.map { member in
                var member = member
                if member.conversationId == conversation, member.userId == PreviewData.me { member.lastReadSeq = read }
                return member
            }
        }
    }

    /// « Famille »'s cards under `-BijeUITestBijoux`: Léa created « Les 30 ans de Rob » there, Tom shared a private
    /// Bijou I am not invited to.
    private static var bijouCardMessages: [MessageDTO] {
        let rob = PreviewData.bijoux(now: bijouxNow).first { $0.id == "rob" }!
        return [
            MessageDTO(id: "card-rob", conversationId: "famille", seq: 7, authorId: "lea", kind: "bijou",
                       body: "💎 Bijou : Les 30 ans de Rob", createdAt: PreviewData.now.addingTimeInterval(-600),
                       bijou: BijouCardDTO(id: "rob", title: rob.title, startsAt: rob.startsAt, endsAt: rob.endsAt,
                                           location: rob.location, visibility: .private_, counts: rob.counts,
                                           goingPreview: ["lea"], header: "created", visible: true,
                                           myStatus: .invited, hasMyStatus: true)),
            MessageDTO(id: "card-secret", conversationId: "famille", seq: 8, authorId: "tom", kind: "bijou",
                       body: "💎 Bijou : Anniversaire surprise", createdAt: PreviewData.now.addingTimeInterval(-300),
                       bijou: BijouCardDTO(id: "secret", title: "Anniversaire surprise",
                                           startsAt: rob.startsAt.addingTimeInterval(7 * 86400 - 2 * 3600),
                                           visibility: .private_, header: "shared", visible: false)),
        ]
    }

    /// My « Qui est chaud ? » suggestion in « Famille »: Léa and Tom are keen on a beer tomorrow evening.
    static var bijouSuggestionFixture: BijouSuggestionDTO {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: bijouxNow)!
        return BijouSuggestionDTO(id: "suggestion-beer", conversationId: "famille", sourceMessageId: "m1",
                                  title: "Bière demain soir",
                                  startsAt: Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: tomorrow),
                                  yesUserIds: ["lea", "tom"], createdAt: bijouxNow)
    }

    static let quickReactionsFixture = ["🔥", "🎉", "👍", "❤️", "😂", "😮", "😢", "🙏"]

    /// With fixtures, a change to one of my own quick-reaction lists is written straight to the store
    /// (as the sync after a successful request would). The group's list needs the server: unchanged.
    static func setQuickReactionsLocally(store: Store, _ emojis: [String]?, scope: QuickReactions.Scope) throws {
        guard let change = QuickReactions.change(emojis) else { return }
        try store.setQuickReactionPref(change.emojis, scope: scope)
    }

    /// With fixtures, a change to my settings is written straight to the store (as the server's
    /// answer would be).
    static func setSettingsLocally(store: Store, _ change: UpdateSettingsRequest) throws {
        try store.setSettings(change)
    }

    /// Same for my choice of others' styles in one conversation.
    static func setConversationSettingsLocally(store: Store, _ change: ConversationSettingsRequest,
                                               conversationId: String) throws {
        try store.setConversationSettings(change, conversationId: conversationId)
    }

    /// Same for my « Enregistrer les photos reçues » choice in one conversation.
    static func setConversationAutoSaveLocally(store: Store, conversationId: String, value: Bool?) throws {
        try store.setAutoSavePhotos(value, conversationId: conversationId)
    }

    private static let mentionMessages: [MessageDTO] = [
        PreviewData.message("mn1", seq: 7, author: "lea", body: "@Justin tu passes prendre **@Marie Claire** ? Et `@Tom` non.", minutesAgo: 1),
        PreviewData.message("mn2", seq: 8, author: PreviewData.me, body: "Oui, @Marie Claire et @ia, j'arrive.", minutesAgo: 0.5),
    ]

    private static let voiceMessages: [MessageDTO] = [
        MessageDTO(id: "v1", conversationId: "famille", seq: 9, authorId: "lea", kind: "voice", body: "",
                   mediaId: "voice-1", createdAt: PreviewData.now.addingTimeInterval(-90),
                   voice: VoiceDTO(durationMs: 42_000, status: "done", transcript: "On se retrouve à 19h devant le cinéma.")),
        MessageDTO(id: "v2", conversationId: "famille", seq: 10, authorId: "tom", kind: "voice", body: "",
                   mediaId: "voice-2", createdAt: PreviewData.now.addingTimeInterval(-60),
                   voice: VoiceDTO(durationMs: 95_000, status: "done",
                                   transcript: "Alors pour samedi je pensais apporter le gâteau, et j'arriverai vers midi si le train est à l'heure.",
                                   summary: "Tom apporte le gâteau et arrive vers midi.")),
        MessageDTO(id: "v3", conversationId: "famille", seq: 11, authorId: PreviewData.me, kind: "voice", body: "",
                   mediaId: "voice-3", createdAt: PreviewData.now.addingTimeInterval(-30),
                   voice: VoiceDTO(durationMs: 3_000, status: "failed")),
    ]

    private static let fileMessages: [MessageDTO] = [
        MessageDTO(id: "fl1", conversationId: "famille", seq: 9, authorId: "tom", kind: "file",
                   body: "Le compte rendu de samedi", mediaId: "file-1", createdAt: PreviewData.now.addingTimeInterval(-60),
                   file: FileDTO(name: "Compte rendu été 2026.pdf", size: 1_234_567, mime: "application/pdf")),
        MessageDTO(id: "fl2", conversationId: "famille", seq: 10, authorId: PreviewData.me, kind: "file", body: "",
                   mediaId: "file-2", createdAt: PreviewData.now.addingTimeInterval(-30),
                   file: FileDTO(name: "budget.xlsx", size: 12_345,
                                 mime: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")),
    ]

    private static let pollMessages: [MessageDTO] = {
        let me = PreviewData.me
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: PreviewData.now)!
        let evening = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: tomorrow)!
        let polls: [(id: String, author: String, poll: PollDTO)] = [
            ("poll-lea", "lea", PollDTO(
                question: "On dîne où samedi ?", allowAdd: true, closesAt: evening, voterCount: 3,
                options: [PollOptionDTO(id: "pizza", text: "Pizza chez Marcello", votes: 2, voters: ["tom", me]),
                          PollOptionDTO(id: "sushis", text: "Sushis", votes: 1, voters: ["lea"]),
                          PollOptionDTO(id: "maison", text: "On cuisine à la maison", votes: 0, voters: [])],
                myVotes: ["pizza"])),
            ("poll-me", me, PollDTO(
                question: "Quels jours vous vont ?", multiple: true, voterCount: 3,
                options: [PollOptionDTO(id: "samedi", text: "Samedi", votes: 3, voters: ["lea", "tom", me]),
                          PollOptionDTO(id: "dimanche", text: "Dimanche", votes: 1, voters: [me]),
                          PollOptionDTO(id: "vendredi", text: "Vendredi soir", votes: 1, voters: ["lea"])],
                myVotes: ["samedi", "dimanche"])),
            ("poll-tom", "tom", PollDTO(
                question: "Mer ou montagne ?", anonymous: true, closedAt: PreviewData.now, voterCount: 4,
                options: [PollOptionDTO(id: "mer", text: "Mer", votes: 3, voters: nil),
                          PollOptionDTO(id: "montagne", text: "Montagne", votes: 1, voters: nil)],
                myVotes: ["mer"])),
        ]
        return polls.enumerated().map { index, item in
            MessageDTO(id: item.id, conversationId: "famille", seq: Int64(9 + index), authorId: item.author, kind: "poll",
                       body: "📊 Sondage : \(item.poll.question)",
                       createdAt: PreviewData.now.addingTimeInterval(Double(index - 3) * 20), poll: item.poll)
        }
    }()

    /// With fixtures, a vote is written straight to the store (as the server's answer would be).
    static func votePollLocally(store: Store, me: String, messageId: String, optionIds: [String]) async throws {
        try await store.writer.write { db in
            guard var record = try MessageRecord.fetchOne(db, key: messageId), let poll = record.poll else { return }
            record.poll = PollRules.applying(optionIds, to: poll, me: me)
            try record.save(db)
        }
    }

    private static let markdownMessages: [MessageDTO] = [
        PreviewData.message("md1", seq: 7, author: "lea", body: """
            # Samedi
            On fait **comme ça**, _sans_ ~~retard~~ :
            - Tom : le `dessert`
            - moi : les jeux
            1. midi pile
            2) apéro
            > Pas avant 12 h,
            > sinon je dors.
            ```
            let heure = 12
            ```
            Plan : [la carte](https://exemple.fr/plan) ou https://exemple.fr/a_b
            """, minutesAgo: 1),
        PreviewData.message("md2", seq: 8, author: PreviewData.me, body: """
            ## Ok !
            **Noté**, voir [le lien](https://exemple.fr) et `code`
            > cité
            - un point
            """, minutesAgo: 0.5),
    ]

    static func toggleReactionLocally(store: Store, me: String, messageId: String, emoji: String,
                                      isMine: Bool) async throws {
        try await store.writer.write { db in
            if isMine {
                _ = try ReactionRecord.deleteOne(db, key: ["messageId": messageId, "userId": me, "emoji": emoji])
            } else {
                try ReactionRecord(messageId: messageId, userId: me, emoji: emoji, createdAt: Date()).save(db)
            }
        }
    }

    static func fixtureTokens() -> TokenStore { InMemoryTokenStore("uitest") }

    /// `-BijeUITestSection` and `-BijeUITestOpenBijou`.
    @MainActor
    static func applyNavigation(to navigator: AppNavigator) {
        let defaults = UserDefaults.standard
        switch defaults.string(forKey: "BijeUITestSection") {
        case "bijoux": navigator.section = .bijoux
        case "settings": navigator.section = .settings
        default: break
        }
        if let id = defaults.string(forKey: "BijeUITestOpenBijou") { navigator.pendingBijouId = id }
        #if os(macOS)
        if usesFixtures && appStoreLook { NSApp.appearance = NSAppearance(named: .aqua) }
        if let size = defaults.string(forKey: "BijeUITestWindowSize").flatMap(UITestHooks.windowSize) {
            Task { @MainActor in
                for _ in 0..<50 where mainWindow == nil { try? await Task.sleep(for: .milliseconds(100)) }
                guard let window = mainWindow else { return }
                let origin = window.screen?.visibleFrame.origin ?? window.frame.origin
                window.setFrame(NSRect(origin: origin, size: size), display: true)
            }
        }
        if let path = defaults.string(forKey: "BijeUITestSnapshot") {
            let delay = defaults.object(forKey: "BijeUITestSnapshotDelay") == nil
                ? 5 : defaults.double(forKey: "BijeUITestSnapshotDelay")
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(delay))
                guard let window = mainWindow, let view = window.contentView?.superview ?? window.contentView else { return }
                let scale = defaults.object(forKey: "BijeUITestSnapshotScale") == nil
                    ? window.backingScaleFactor : CGFloat(defaults.double(forKey: "BijeUITestSnapshotScale"))
                try? snapshotPNG(of: view, scale: scale)?.write(to: URL(fileURLWithPath: path), options: .atomic)
            }
        }
        #endif
    }

    #if os(macOS)
    @MainActor private static var mainWindow: NSWindow? {
        NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil })
    }

    /// « 1440x900 » → 1440 × 900 points.
    private static func windowSize(_ text: String) -> NSSize? {
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        return NSSize(width: parts[0], height: parts[1])
    }

    /// The view drawn at `scale` pixels per point, on white and without an alpha channel (the App Store refuses one;
    /// the window's rounded corners are transparent).
    @MainActor private static func snapshotPNG(of view: NSView, scale: CGFloat) -> Data? {
        let bounds = view.bounds
        let width = Int((bounds.width * scale).rounded()), height = Int((bounds.height * scale).rounded())
        guard width > 0, height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = bounds.size
        view.cacheDisplay(in: bounds, to: rep)
        guard let drawn = rep.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(drawn, in: rect)
        return context.makeImage().flatMap(UITestHooks.pngData)
    }
    #endif

    /// See `-BijeUITestAppStore`: the picture every photo shows, a sunset over the sea (4:3, drawn, no file).
    static let fixturePicture: Data? = {
        let width = 1200, height = 900
        let w = CGFloat(width), h = CGFloat(height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        func gradient(_ top: CGColor, _ bottom: CGColor, from: CGFloat, to: CGFloat) {
            guard let shading = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray,
                                           locations: [0, 1]) else { return }
            context.drawLinearGradient(shading, start: CGPoint(x: 0, y: from), end: CGPoint(x: 0, y: to),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        // Core Graphics counts from the bottom. The sky, then the sun half set behind the sea, then the beach.
        gradient(CGColor(srgbRed: 0.42, green: 0.45, blue: 0.78, alpha: 1),
                 CGColor(srgbRed: 1.0, green: 0.72, blue: 0.48, alpha: 1), from: h, to: h * 0.42)
        context.setFillColor(CGColor(srgbRed: 1.0, green: 0.93, blue: 0.70, alpha: 1))
        context.fillEllipse(in: CGRect(x: w * 0.58 - 110, y: h * 0.42 - 110, width: 220, height: 220))
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: h * 0.18, width: w, height: h * 0.24))
        gradient(CGColor(srgbRed: 0.26, green: 0.46, blue: 0.66, alpha: 1),
                 CGColor(srgbRed: 0.14, green: 0.32, blue: 0.50, alpha: 1), from: h * 0.42, to: h * 0.18)
        context.restoreGState()
        // The sun's reflection on the water.
        context.setFillColor(CGColor(srgbRed: 1.0, green: 0.85, blue: 0.60, alpha: 0.55))
        for (index, line) in [0.40, 0.37, 0.34, 0.31, 0.28].enumerated() {
            let half = 100 - CGFloat(index) * 16
            context.fill(CGRect(x: w * 0.58 - half, y: h * CGFloat(line), width: half * 2, height: 6))
        }
        context.setFillColor(CGColor(srgbRed: 0.93, green: 0.82, blue: 0.62, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.18))
        return context.makeImage().flatMap(UITestHooks.pngData)
    }()

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The delay counts from the moment a conversation is open, so the test does not depend on
    /// how long the launch took.
    @MainActor
    static func scheduleNotificationTap(on navigator: AppNavigator, accounts: AccountManager) {
        let defaults = UserDefaults.standard
        let session = FirstSession(accounts: accounts)
        if let bijouId = defaults.string(forKey: "BijeUITestNotificationBijou") {
            Task { @MainActor in
                while session.live == nil { try? await Task.sleep(for: .milliseconds(100)) }
                try? await Task.sleep(for: .seconds(2))
                // The APNs shape: `bijou_id` and no `type` (server/src/push/apns.rs).
                NotificationRouting.open(userInfo: ["aps": ["alert": ["title": "💎 Bijou"]], "bijou_id": bijouId])
            }
        }
        if usesFixtures, ProcessInfo.processInfo.arguments.contains("-BijeUITestCommands") {
            Task { @MainActor in
                while session.live == nil { try? await Task.sleep(for: .milliseconds(100)) }
                session.live?.slash.use(commandsFixture)
            }
        }
        if let id = defaults.string(forKey: "BijeUITestOpenConversation") {
            Task { @MainActor in
                while session.live == nil { try? await Task.sleep(for: .milliseconds(100)) }
                try? await Task.sleep(for: .seconds(1))
                navigator.pendingConversationId = id
            }
        }
        guard let id = defaults.string(forKey: "BijeUITestNotificationTap") else { return }
        let delay = defaults.double(forKey: "BijeUITestNotificationDelay")
        Task { @MainActor in
            while session.live?.openConversationId == nil { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .seconds(delay))
            // `-BijeUITestNotificationMessage <id>`: the push names its message (#50).
            if let message = defaults.string(forKey: "BijeUITestNotificationMessage") {
                navigator.notifiedMessage = NotifiedMessage(conversationId: id, messageId: message)
            }
            navigator.pendingConversationId = id
        }
    }
}

/// See `-BijeUITestAppStore`: a socket that never connects nor reports a failure.
final class UITestSilentSocket: SocketClient, @unchecked Sendable {
    let events: AsyncStream<SocketEvent>
    private let continuation: AsyncStream<SocketEvent>.Continuation

    init() {
        (events, continuation) = AsyncStream.makeStream(of: SocketEvent.self)
    }

    func start() {}
    func stop() {}
    func sendTyping(conversationId: String) {}
}

/// The first account's session, as the single session the UI test hooks wait for.
@MainActor
struct FirstSession {
    let accounts: AccountManager
    var live: LiveSession? { accounts.lives.first?.live }
}

/// A dot the fixtures show in place of the session's (`publicGroupsDot`).
@MainActor
@Observable
final class FixtureDot {
    var isShown: Bool

    init(isShown: Bool) {
        self.isShown = isShown
    }
}

/// See `-BijeUITestCaptureLinks`.
struct UITestLinkCapture: ViewModifier {
    @State private var opened: URL?

    func body(content: Content) -> some View {
        if ProcessInfo.processInfo.arguments.contains("-BijeUITestCaptureLinks") {
            content
                .environment(\.openURL, OpenURLAction { url in
                    opened = url
                    return .handled
                })
                .overlay(alignment: .top) {
                    if let opened {
                        Text(opened.absoluteString).font(.caption2).accessibilityIdentifier("uitest.openedURL")
                    }
                }
        } else {
            content
        }
    }
}
#endif
