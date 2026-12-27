import XCTest
@testable import BijeKit

/// Every example of `contract/fixtures/` decodes into the app's types (the older ones are in DTODecodingTests).
final class ContractFixturesTests: XCTestCase {
    private let lea = "8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b"
    private let tom = "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c"
    private let famille = "c0000000-0000-4000-8000-00000000000a"

    func testProfileAnswers() throws {
        let users = try Fixture.decode(UsersResponse.self, "users").users
        XCTAssertEqual(users.map(\.id), [BotUser.id, "00000000-0000-4000-8000-000000000007",
                                         "00000000-0000-4000-8000-000000000100", lea, tom])
        XCTAssertEqual(users.filter { $0.kind == "bot" }.map(\.displayName), ["ia", "venAIr"], "an AI persona is a bot like ia")
        let system = users.map(UserRecord.init).filter(\.isSystem)
        XCTAssertEqual(system.map(\.displayName), ["bije_app"], "the system account (#213)")
        XCTAssertEqual(system.map(\.isBot), [false], "not an AI: no « IA » tag")
        let me = try Fixture.decode(UserDTO.self, "user")
        XCTAssertEqual(me.bubbleColor, "#1E3A5F")
        XCTAssertEqual(me.font, "rounded")
    }

    /// `GET /users/me` (multi-server): my UserDto plus `server_admin`; register and login answer the same `user`.
    func testMeAnswers() throws {
        let me = try Fixture.decode(MeDTO.self, "user")
        XCTAssertEqual(me.user.id, lea)
        XCTAssertEqual(me.user.displayName, "Léa")
        XCTAssertTrue(me.serverAdmin)
        let session = try Fixture.decode(SessionResponse.self, "session")
        XCTAssertEqual(session.user.id, lea, "the session's user still decodes as a UserDTO")
        let older = try BijeJSON.decoder().decode(MeDTO.self, from: Data(#"{"id":"u","display_name":"Ana","kind":"human"}"#.utf8))
        XCTAssertFalse(older.serverAdmin, "an older server omits it")
    }

    /// `GET /server/info`, `PATCH /server/info`, `PUT` and `DELETE /server/icon` (multi-server).
    func testServerInfo() throws {
        let info = try Fixture.decode(ServerInfoDTO.self, "server_info")
        XCTAssertEqual(info.name, "Asso du quartier")
        XCTAssertEqual(info.shortName, "Asso")
        XCTAssertEqual(info.color, "#7c3aed")
        XCTAssertEqual(info.iconUrl, "https://bije.example.org/server/icon?v=6f5e4d3c2b1a4f0e9d8c7b6a5f4e3d2c")
        XCTAssertNotNil(info.updatedAt)
        XCTAssertEqual(ServerPalette.normalized(info.color), "#7c3aed", "one of the palette")
    }

    func testConversationAndMessageAnswers() throws {
        let created = try Fixture.decode(ConversationWithMembers.self, "conversation_with_members")
        XCTAssertEqual(created.conversation.title, "Voisins")
        XCTAssertEqual(created.conversation.visibility, "public")
        XCTAssertEqual(created.members.map(\.role), ["admin", "member"])
        XCTAssertEqual(created.conversation.ownerUserId, lea)
        XCTAssertEqual(created.conversation.newMemberRole, "member")
        XCTAssertEqual(created.conversation.avatarEmoji, "🏡", "a group's emoji in place of a photo")
        XCTAssertNil(created.conversation.avatarMediaId)
        XCTAssertEqual(created.skippedMemberIds, [], "the people who blocked me, left out of a new group (#3)")
        let conversation = try Fixture.decode(ConversationDTO.self, "conversation")
        XCTAssertNotNil(conversation.avatarMediaId)
        XCTAssertNil(conversation.avatarEmoji, "a group with a photo has no emoji")
        XCTAssertEqual(conversation.visibility, "private")
        XCTAssertEqual(conversation.quickReactions, ["👍", "🎉"])
        XCTAssertEqual(conversation.kingUserId, lea)
        XCTAssertEqual(conversation.description, "Les nouvelles de la famille")
        XCTAssertEqual(conversation.aiInstructions, "Réponds avec un emoji à la fin.")
        XCTAssertEqual(conversation.ownerUserId, lea)
        XCTAssertEqual(conversation.newMemberRole, "member")
        let message = try Fixture.decode(MessageDTO.self, "message")
        XCTAssertEqual(message.seq, 4)
        XCTAssertEqual(message.replyToId, "a0000000-0000-4000-8000-000000000001")
        XCTAssertEqual(message.linkPreview, LinkPreviewDTO(
            url: "https://www.exemple.fr/article", siteName: "Exemple", title: "Titre de la page",
            description: "Début de la description.", imageMediaId: "d0000000-0000-4000-8000-000000000007",
            imageWidth: 1200, imageHeight: 630))
        XCTAssertEqual(try Fixture.decode(ReadResponse.self, "read").seq, 4)
    }

    /// The voice examples (#14).
    func testVoiceAnswersDecodeWithTheCurrentTypes() throws {
        let upload = try Fixture.decode(UploadResponse.self, "upload_voice")
        XCTAssertEqual(upload.mime, "audio/mp4")
        XCTAssertEqual(upload.durationMs, 42_000)
        let pending = try Fixture.decode(MessageDTO.self, "voice_message_pending")
        XCTAssertEqual(pending.kind, "voice")
        XCTAssertEqual(pending.voice?.status, "pending")
        let done = try Fixture.decode(MessageDTO.self, "voice_message")
        XCTAssertEqual(done.seq, 7)
        XCTAssertEqual(done.voice?.status, "done")
        XCTAssertEqual(done.voice?.durationMs, 90_000)
        XCTAssertNotNil(done.voice?.transcript)
        XCTAssertNotNil(done.voice?.summary)
        XCTAssertEqual(done.voice?.audioExpired, false)
    }

    /// The file examples: a file message with its caption, and the upload's answer with the name kept.
    func testFileAnswersDecodeWithTheCurrentTypes() throws {
        let message = try Fixture.decode(MessageDTO.self, "file_message")
        XCTAssertEqual(message.kind, "file")
        XCTAssertEqual(message.seq, 8)
        XCTAssertEqual(message.body, "Le compte rendu de la réunion")
        XCTAssertEqual(message.file, FileDTO(name: "Compte rendu été 2026.pdf", size: 1_234_567, mime: "application/pdf"))
        let upload = try Fixture.decode(UploadResponse.self, "upload_file")
        XCTAssertEqual(upload.fileName, "Compte rendu été 2026.pdf")
        XCTAssertEqual(upload.mime, "application/pdf")
        XCTAssertEqual(upload.size, 1_234_567)
        XCTAssertEqual(upload.id, message.mediaId)
        // Every other message and upload carries `file: null` / `file_name: null`.
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "message").file)
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "voice_message").file)
        XCTAssertNil(try Fixture.decode(UploadResponse.self, "upload").fileName)
        XCTAssertNil(try Fixture.decode(UploadResponse.self, "upload_voice").fileName)
    }

    /// `via_agent`: a message the author's AI agent sent; absent from older servers, so not from an agent.
    func testViaAgentDecodesAndIsStored() throws {
        let message = try Fixture.decode(MessageDTO.self, "message")
        XCTAssertEqual(message.viaAgent, false)
        var sent = message
        sent.viaAgent = true
        XCTAssertTrue(MessageRecord(sent).viaAgent)
        sent.viaAgent = nil
        XCTAssertFalse(MessageRecord(sent).viaAgent, "an older server never marks a message")
    }

    /// `translation` (`/traduire`, 2026-11-04): the label and the original of a translated message; null on the
    /// others, and absent from older servers.
    func testTranslationDecodesAndIsStored() throws {
        let translated = try Fixture.decode(MessageDTO.self, "translated_message")
        XCTAssertEqual(translated.body, "See you Saturday?")
        XCTAssertEqual(translated.translation, TranslationDTO(kind: "own", from: "fr", to: "en",
                                                              label: "🌐 Traduit du français",
                                                              original: "On se voit samedi ?"))
        XCTAssertEqual(MessageRecord(translated).translation, translated.translation)
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "message").translation)
        let quoted = #"{"kind":"quoted","from":null,"to":"fr","label":"🌐 Traduction du message de Ana","original":null}"#
        let decoded = try BijeJSON.decoder().decode(TranslationDTO.self, from: Data(quoted.utf8))
        XCTAssertEqual(decoded.kind, "quoted")
        XCTAssertNil(decoded.from)
        XCTAssertNil(decoded.original)
    }

    /// « Traduire » for me alone (2026-11-07): the answer of `POST /messages/{id}/translation`, stored as is, and the
    /// languages of « Traduire en… », in the list's order.
    func testPrivateTranslationAnswers() throws {
        let translation = try Fixture.decode(PrivateTranslationDTO.self, "private_translation")
        XCTAssertEqual(translation, PrivateTranslationDTO(messageId: "a0000000-0000-4000-8000-000000000005", to: "fr",
                                                          from: "en", label: "🌐 Traduit de l'anglais",
                                                          text: "On se voit samedi ?"))
        let record = PrivateTranslationRecord(translation)
        XCTAssertEqual(record.messageId, translation.messageId)
        XCTAssertEqual(record.language, "fr")
        XCTAssertEqual(record.sourceLanguage, "en")
        XCTAssertEqual(record.translatedText, "On se voit samedi ?")
        let unknown = #"{"message_id":"m1","to":"fr","from":null,"label":"🌐 Traduit","text":"Salut"}"#
        XCTAssertNil(try BijeJSON.decoder().decode(PrivateTranslationDTO.self, from: Data(unknown.utf8)).from,
                     "a language detected outside the list")
        let languages = try Fixture.decode([TranslationLanguage].self, "translation_languages")
        XCTAssertEqual(languages, [TranslationLanguage(code: "fr", name: "français"),
                                   TranslationLanguage(code: "en", name: "anglais"),
                                   TranslationLanguage(code: "es", name: "espagnol")])
    }

    /// The GIF examples (#13): an animated message, the search page, the upload of a GIF.
    func testGifAnswersDecodeWithTheCurrentTypes() throws {
        let message = try Fixture.decode(MessageDTO.self, "gif_message")
        XCTAssertEqual(message.kind, "image")
        XCTAssertEqual(message.body, "")
        XCTAssertEqual(message.authorId, tom)
        XCTAssertEqual(message.replyToId, "a0000000-0000-4000-8000-000000000005")
        XCTAssertEqual(message.image, ImageDTO(mime: "image/webp", width: 498, height: 280, animated: true))
        let upload = try Fixture.decode(UploadResponse.self, "upload_gif")
        XCTAssertEqual(upload.id, message.mediaId)
        XCTAssertEqual(upload.mime, "image/webp")
        XCTAssertEqual(upload.width, 498)
        XCTAssertNil(upload.fileName)
        let page = try Fixture.decode(GifPage.self, "gif_search")
        XCTAssertTrue(page.hasNext)
        XCTAssertEqual(page.items, [GifItem(id: "chat-qui-danse-7Hx2", title: "Chat qui danse", width: 220, height: 124),
                                    GifItem(id: "bravo-applaudissements-k3Lm", title: "Bravo", width: 200, height: 200)])
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "message").image)
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "file_message").image)
    }

    /// `GET /conversations/public` (#15), with what a group's row shows of its activity (2026-10-20).
    func testPublicConversations() throws {
        let page = try Fixture.decode(PublicConversationsResponse.self, "public_conversations")
        XCTAssertEqual(page.listedAt, "2026-10-20T09:15:02.123456Z")
        let groups = page.conversations
        XCTAssertEqual(groups, [PublicConversationDTO(
            id: "c0000000-0000-4000-8000-00000000000c", title: "Voisins", avatarMediaId: "7b6a5f4e-3d2c-4b1a-9f0e-8d7c6b5a4f3e",
            description: "Entraide et apéros de l'immeuble", memberCount: 2, isMember: false, isNew: true,
            lastMessageAt: Timestamp.parse("2026-10-19T18:42:07.512345Z"), messagesPerMonth: 13,
            activity: [0, 3, 1, 0, 5, 2, 8, 4])])
        XCTAssertNotNil(groups.first?.lastMessageAt)
        XCTAssertNil(groups.first?.avatarEmoji, "a group with a photo has no emoji")
    }

    /// A server older than the activity omits the new keys: nothing new, no activity shown.
    func testPublicConversationsFromAnOlderServer() throws {
        let json = #"""
        {"conversations":[{"id":"v","title":"Voisins","avatar_media_id":null,"description":null,"member_count":2,
        "is_member":false}]}
        """#
        let group = try XCTUnwrap(try BijeJSON.decoder().decode(PublicConversationsResponse.self, from: Data(json.utf8))
            .conversations.first)
        XCTAssertEqual(group, PublicConversationDTO(id: "v", title: "Voisins", memberCount: 2, isMember: false))
        XCTAssertNil(group.avatarEmoji, "no emoji from a server older than the feature")
        XCTAssertFalse(group.isNew)
        XCTAssertNil(group.lastMessageAt)
        XCTAssertNil(group.messagesPerMonth)
        XCTAssertNil(group.activity)
        let silent = #"{"id":"s","title":"S","member_count":0,"is_member":false,"is_new":false,"last_message_at":null,"#
            + #""messages_per_month":0,"activity":[0,0,0,0,0,0,0,0]}"#
        let quiet = try BijeJSON.decoder().decode(PublicConversationDTO.self, from: Data(silent.utf8))
        XCTAssertNil(quiet.lastMessageAt, "a group without any message")
        XCTAssertEqual(quiet.messagesPerMonth, 0)
        XCTAssertEqual(quiet.activity, [0, 0, 0, 0, 0, 0, 0, 0])
    }

    func testQuickReactions() throws {
        let quick = try Fixture.decode(QuickReactionsResponse.self, "quick_reactions")
        XCTAssertEqual(quick.global, ["❤️", "😂"])
        XCTAssertEqual(quick.conversations.first?.emojis, ["🎉"])
    }

    func testSettings() throws {
        // Away from their defaults, so a key read under the wrong name would fail. The fixture still
        // carries `conversations_by_folder` (sent for older apps): ignored.
        XCTAssertEqual(try Fixture.decode(SettingsDTO.self, "settings"), SettingsDTO(
            showOthersStyles: false,
            conversations: [ConversationSettingsDTO(conversationId: famille, showOthersStyles: true)],
            autoSavePhotos: true,
            autoSavePhotosOverrides: [AutoSaveOverrideDTO(conversationId: famille, autoSavePhotos: false)],
            autoSaveVideos: true,
            termsAccepted: true,
            blockedUserIds: [tom]))
    }

    /// « Médias, liens et fichiers » (2026-10-20): a page of the media tab, newest first.
    func testSharedPage() throws {
        let page = try Fixture.decode(SharedPageDTO.self, "shared_page")
        XCTAssertEqual(page.messages.map(\.seq), [11])
        XCTAssertNil(page.nextBefore)
        let photo = try XCTUnwrap(page.messages.first)
        XCTAssertEqual(photo.kind, "image")
        XCTAssertEqual(photo.conversationId, famille)
        XCTAssertEqual(photo.authorId, tom)
        XCTAssertEqual(photo.mediaId, "d0000000-0000-4000-8000-00000000000c")
        XCTAssertEqual(photo.image, ImageDTO(mime: "image/jpeg", width: 1600, height: 1200, animated: false))
    }

    /// The AI memory (2026-10-15).
    func testAiMemoryAnswers() throws {
        let memory = try Fixture.decode(AiMemoryResponse.self, "ai_memory")
        XCTAssertTrue(memory.enabled)
        XCTAssertNotNil(memory.updatedAt)
        XCTAssertEqual(memory.backfill, AiMemoryBackfill(done: 1200, total: 2000))
        XCTAssertEqual(memory.people.first?.userId, tom)
        XCTAssertEqual(memory.people.first?.items.first?.text, "Tom est végétarien et n'aime pas la coriandre.")
        XCTAssertEqual(memory.topics.count, 1)
        XCTAssertEqual(memory.dynamics.first?.id, "e0000000-0000-4000-8000-000000000003")
        XCTAssertEqual(try Fixture.decode(ConversationDTO.self, "conversation").aiMemoryEnabled, false)
        let events = try Fixture.decode(SyncResponse.self, "sync_events").events
        XCTAssertEqual(events[11].payload, .aiMemoryChanged(famille))
    }

    func testStats() throws {
        let board = try Fixture.decode(LeaderboardResponse.self, "leaderboard")
        XCTAssertEqual(board.entries.map(\.score), [3, 1])
        XCTAssertEqual(board.kingUserId, lea)
        let stats = try Fixture.decode(MyStatsResponse.self, "my_stats")
        XCTAssertEqual(stats.received, 3)
        XCTAssertEqual(stats.receivedPrevious, 2)
        XCTAssertEqual(stats.fans.first?.userId, tom)
        XCTAssertEqual(stats.starMessage?.body, "Je viens !")
        XCTAssertEqual(stats.crowns, [famille])
    }

    /// `period=all` omits the previous-period keys instead of sending null.
    func testStatsForAllHaveNoPreviousPeriod() throws {
        let json = #"""
        {"period":"all","received":3,"given":1,"fans":[],"favorites":[],"top_received_emoji":null,
        "top_given_emoji":null,"star_message":null,"crowns":[]}
        """#
        let stats = try BijeJSON.decoder().decode(MyStatsResponse.self, from: Data(json.utf8))
        XCTAssertNil(stats.receivedPrevious)
        XCTAssertNil(stats.givenPrevious)
    }

    func testWebSocketFrames() throws {
        let frames = try XCTUnwrap(try JSONSerialization.jsonObject(with: Fixture.data("ws_frames")) as? [[String: Any]])
        let decoded = try frames.map { frame in
            ServerFrame.decode(String(decoding: try JSONSerialization.data(withJSONObject: frame), as: UTF8.self))
        }
        XCTAssertEqual(decoded, [
            nil, // pong: answered at the socket level, no event
            .presence(userId: tom, online: true),
            .typing(conversationId: famille, userId: tom),
            .poke,
        ])
    }

    /// The Bijoux examples (`bijou`, `bijoux_page`, `bijou_message`, `bijou_message_hidden`, `bijou_suggestion`,
    /// `calendar_feed`) all decode, with the values of the contract.
    func testBijouxExamples() throws {
        let bijou = try Fixture.decode(BijouDTO.self, "bijou")
        XCTAssertEqual(bijou.id, "b0000000-0000-4000-8000-000000000001")
        XCTAssertEqual(bijou.ownerId, lea)
        XCTAssertEqual(bijou.endsAt, Timestamp.parse("2026-11-14T23:00:00Z"))
        XCTAssertEqual(try Fixture.decode(BijouPage.self, "bijoux_page").items, [bijou])
        let card = try XCTUnwrap(try Fixture.decode(MessageDTO.self, "bijou_message").bijou)
        XCTAssertEqual(card.id, bijou.id)
        XCTAssertEqual(card.visibility, .public_)
        XCTAssertEqual(try XCTUnwrap(try Fixture.decode(MessageDTO.self, "bijou_message_hidden").bijou).visibility, .private_)
        XCTAssertEqual(try Fixture.decode(BijouSuggestionsResponse.self, "bijou_suggestion").suggestions.first?.yesUserIds, [tom])
        XCTAssertEqual(try Fixture.decode(CalendarFeedDTO.self, "calendar_feed").offered, false)
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "message").bijou)
    }

    /// `GET /conversations/{id}/bijoux` (spec 2026-11-20-conversation-bijoux-design.md): `{"bijoux":[BijouDTO]}`, no
    /// paging, each Bijou born in that conversation.
    func testConversationBijouxExample() throws {
        let page = try Fixture.decode(BijouPage.self, "conversation_bijoux")
        XCTAssertNil(page.nextBefore, "no paging")
        let bijou = try XCTUnwrap(page.items.first)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(bijou.id, "b0000000-0000-4000-8000-000000000001")
        XCTAssertEqual(bijou.originConversationId, famille)
        XCTAssertEqual(bijou.title, "Les 30 ans de Rob")
        XCTAssertEqual(bijou.myStatus, .going)
    }

    /// The « / » commands (#267, #285, #319): the list, the reminders and the Bijou draft.
    func testCommandsAndReminders() throws {
        let commands = try Fixture.decode([SlashCommand].self, "commands")
        XCTAssertEqual(commands.map(\.name), ["qui", "rappel", "rappelperso", "rappelatous", "traduire", "reecrire",
                                               "sondage", "bijou"])
        XCTAssertEqual(commands[1].aliases, ["remind"])
        XCTAssertEqual(commands[2].kind, "app")
        XCTAssertEqual(commands[4].aliases, ["translate"])
        XCTAssertEqual(commands[5].aliases, ["réécrire", "rewrite"])

        let reminder = try Fixture.decode(ReminderDTO.self, "reminder")
        XCTAssertEqual(reminder, ReminderDTO(id: "f0000000-0000-4000-8000-000000000001", conversationId: famille,
                                             kind: "shared", text: "Acheter le gâteau",
                                             dueAt: try XCTUnwrap(Timestamp.parse("2026-10-24T12:00:00Z")),
                                             replyToId: "a0000000-0000-4000-8000-000000000001", messageId: nil,
                                             createdAt: try XCTUnwrap(Timestamp.parse("2026-10-23T09:30:00Z"))))
        let reminders = try Fixture.decode([ReminderDTO].self, "reminders")
        XCTAssertEqual(reminders.map(\.kind), ["shared", "personal", "quoted"])
        XCTAssertEqual(reminders[2].messageId, "a0000000-0000-4000-8000-000000000005")

        let draft = try Fixture.decode(BijouDraftDTO.self, "bijou_draft")
        XCTAssertEqual(draft, BijouDraftDTO(title: "Soirée chez Max",
                                            startsAt: try XCTUnwrap(Timestamp.parse("2026-10-24T19:00:00Z"))))
        XCTAssertNil(try BijeJSON.decoder().decode(BijouDraftDTO.self,
                                                   from: Data(#"{"title":"x","starts_at":null}"#.utf8)).startsAt)
    }

    /// « Inviter quelqu'un » (spec 2026-12-27-one-click-server-design.md): `POST /invites` (`invite`) and
    /// `GET /invites` (`invite_list`, the most recent first).
    func testInviteExamples() throws {
        let invite = try Fixture.decode(InviteDTO.self, "invite")
        XCTAssertEqual(invite, InviteDTO(code: "9f86d081884c7d65", link: "https://bije.example.org/invite/9f86d081884c7d65",
                                         usesLeft: 10,
                                         expiresAt: try XCTUnwrap(Timestamp.parse("2027-01-03T09:15:00.123456Z")),
                                         createdAt: try XCTUnwrap(Timestamp.parse("2026-12-27T09:15:00.123456Z"))))
        let list = try Fixture.decode(InviteListResponse.self, "invite_list").invites
        XCTAssertEqual(list.first, invite)
        XCTAssertEqual(list.map(\.code), ["9f86d081884c7d65", "2c26b46b68ffc68f"])
        XCTAssertEqual(list.map(\.usesLeft), [10, 1])
        XCTAssertEqual(list[1].expiresAt, Timestamp.parse("2027-01-02T18:40:12Z"))
    }

    /// « Rejoindre » (multi-server rule 11): `GET /auth/invite/{code}` (`invite_info`).
    func testInviteInfoExample() throws {
        XCTAssertEqual(try Fixture.decode(InviteCheckDTO.self, "invite_info"), InviteCheckDTO(valid: true, inviterName: "Léa"))
        let invalid = try BijeJSON.decoder().decode(InviteCheckDTO.self, from: Data(#"{"valid":false,"inviter_name":null}"#.utf8))
        XCTAssertEqual(invalid, InviteCheckDTO(valid: false, inviterName: nil))
    }
}
