import XCTest
@testable import BijeKit

final class DTODecodingTests: XCTestCase {
    func testTimestampsWithAnyFractionLength() throws {
        let base = try XCTUnwrap(Timestamp.parse("2026-09-30T14:03:22Z"))
        XCTAssertEqual(try XCTUnwrap(Timestamp.parse("2026-09-30T14:03:22.123456Z")).timeIntervalSince(base), 0.123456,
                       accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(Timestamp.parse("2026-09-30T14:03:22.5Z")).timeIntervalSince(base), 0.5, accuracy: 0.000001)
        XCTAssertNil(Timestamp.parse("30/09/2026"))
        XCTAssertEqual(Timestamp.format(base), "2026-09-30T14:03:22Z")
    }

    func testFixturesComeFromTheSharedContract() throws {
        XCTAssertEqual(Array(Fixture.directory.pathComponents.suffix(2)), ["contract", "fixtures"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: Fixture.directory.appendingPathComponent("session.json").path))
    }

    func testSessionResponse() throws {
        let session = try Fixture.decode(SessionResponse.self, "session")
        XCTAssertEqual(session.token.count, 64)
        XCTAssertEqual(session.user.displayName, "Léa")
        XCTAssertNil(session.user.avatarMediaId)
        XCTAssertEqual(session.deviceId, "0c9e8d7f-6a5b-4c3d-8e2f-1a0b9c8d7e6f")
    }

    func testSnapshot() throws {
        let response = try Fixture.decode(SyncResponse.self, "sync_snapshot")
        XCTAssertEqual(response.cursor, 57)
        XCTAssertFalse(response.hasMore)
        XCTAssertTrue(response.events.isEmpty)
        let snapshot = try XCTUnwrap(response.snapshot)
        XCTAssertEqual(snapshot.users.first?.kind, "bot")
        XCTAssertEqual(snapshot.users.first?.id, BotUser.id)
        XCTAssertEqual(snapshot.conversations.map(\.kind), ["group", "direct"])
        XCTAssertNil(snapshot.conversations[1].title)
        XCTAssertEqual(snapshot.members[1].mutedUntil, Timestamp.parse("2026-10-01T10:00:00Z"))
        XCTAssertEqual(snapshot.messages[1].replyToId, "a0000000-0000-4000-8000-000000000001")
        XCTAssertEqual(snapshot.messages[1].kind, "image")
        XCTAssertNotNil(snapshot.messages[1].editedAt)
        XCTAssertEqual(snapshot.messages[2].body, "")
        XCTAssertNotNil(snapshot.messages[2].deletedAt)
        XCTAssertNil(snapshot.messages[2].clientId)
        XCTAssertEqual(snapshot.reactions.first?.emoji, "👍")
        XCTAssertEqual(snapshot.users[1].font, "rounded")
        XCTAssertEqual(snapshot.conversations[0].quickReactions, ["👍", "🎉"])
        XCTAssertEqual(snapshot.conversations[0].kingUserId, "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c")
        XCTAssertNil(snapshot.conversations[1].kingUserId)
        XCTAssertEqual(snapshot.conversations.map(\.visibility), ["private", "private"])
        XCTAssertEqual(snapshot.conversations[0].ownerUserId, "8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b")
        XCTAssertEqual(snapshot.conversations[0].newMemberRole, "admin")
        XCTAssertNil(snapshot.conversations[1].ownerUserId, "a direct conversation has no owner")
        XCTAssertNil(snapshot.conversations[1].newMemberRole)
        XCTAssertEqual(snapshot.conversations.map(\.avatarEmoji), ["\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", nil],
                       "the group's emoji, none for a direct conversation")
    }

    func testEveryEventType() throws {
        let response = try Fixture.decode(SyncResponse.self, "sync_events")
        XCTAssertNil(response.snapshot)
        XCTAssertTrue(response.hasMore)
        XCTAssertEqual(response.cursor, 118)
        XCTAssertEqual(response.events.map(\.type), [
            "message.new", "message.updated", "reaction.set", "reaction.unset", "read.updated",
            "conversation.updated", "member.added", "conversation.updated", "member.updated",
            "member.removed", "user.updated", "ai_memory.changed", "quick_reactions.changed", "settings.changed",
            "poll.voted", "bijou.changed", "bijou_suggestion.changed", "public_groups.changed", "server.updated",
        ])
        guard case .messageNew(let message) = response.events[0].payload else { return XCTFail("message.new") }
        XCTAssertEqual(message.seq, 3)
        guard case .reactionSet(let reaction) = response.events[2].payload else { return XCTFail("reaction.set") }
        XCTAssertEqual(reaction.emoji, "👨‍👩‍👧")
        guard case .readUpdated(let read) = response.events[4].payload else { return XCTFail("read.updated") }
        XCTAssertEqual(read.seq, 3)
        guard case .conversationUpdated(let plain) = response.events[5].payload else { return XCTFail("plain") }
        XCTAssertNil(plain.members)
        XCTAssertEqual(plain.conversation.ownerUserId, "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c", "an owner change")
        XCTAssertEqual(plain.conversation.avatarEmoji, "🏡")
        guard case .conversationUpdated(let bundle) = response.events[7].payload else { return XCTFail("bundle") }
        XCTAssertEqual(bundle.conversation.avatarEmoji, "🏡")
        XCTAssertEqual(bundle.members?.count, 1)
        XCTAssertEqual(bundle.messages, [])
        guard case .memberAdded(let added) = response.events[6].payload else { return XCTFail("member.added") }
        XCTAssertEqual(added.user.displayName, "Léa")
        guard case .memberUpdated(let updated) = response.events[8].payload else { return XCTFail("member.updated") }
        XCTAssertTrue(updated.member.markedUnread)
        guard case .memberRemoved(let removed) = response.events[9].payload else { return XCTFail("member.removed") }
        XCTAssertEqual(removed.userId, "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c")
        guard case .userUpdated(let user) = response.events[10].payload else { return XCTFail("user.updated") }
        XCTAssertEqual(user.displayName, "Thomas")
        XCTAssertNil(response.events[10].conversationId)
        XCTAssertEqual(response.events[11].type, "ai_memory.changed")
        XCTAssertEqual(response.events[12].payload, .quickReactionsChanged)
        XCTAssertEqual(response.events[13].payload, .settingsChanged)
        XCTAssertNil(response.events[13].conversationId)
        guard case .pollVoted(let voted) = response.events[14].payload else { return XCTFail("poll.voted") }
        XCTAssertEqual(voted.optionIds.count, 1)
        XCTAssertNil(response.events[14].conversationId, "poll.voted is private, sent to the voter only")
        XCTAssertEqual(response.events[17].payload, .publicGroupsChanged)
        XCTAssertNil(response.events[17].conversationId)
    }

    func testUnknownEventTypeIsKeptAsUnknown() throws {
        let json = #"""
        {"events":[{"id":7,"conversation_id":null,"type":"server.future_thing","payload":{"anything":true},
        "created_at":"2026-09-30T14:10:00Z"}],"snapshot":null,"cursor":7,"has_more":false}
        """#
        let response = try BijeJSON.decoder().decode(SyncResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.events.first?.payload, .unknown("server.future_thing"))
    }

    /// Older servers may still emit `folders.changed` (folders were removed, #155): read as unknown.
    func testFoldersChangedIsUnknown() throws {
        let json = #"""
        {"events":[{"id":8,"conversation_id":null,"type":"folders.changed","payload":{},
        "created_at":"2026-09-30T14:10:00Z"}],"snapshot":null,"cursor":8,"has_more":false}
        """#
        let response = try BijeJSON.decoder().decode(SyncResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.events.first?.payload, .unknown("folders.changed"))
    }

    func testOtherResponses() throws {
        let devices = try Fixture.decode(DevicesResponse.self, "devices").devices
        XCTAssertEqual(devices.map(\.current), [true, false])
        XCTAssertNil(devices[1].name)
        XCTAssertTrue(devices[0].hasPush)
        let summary = try Fixture.decode(SummaryResponse.self, "summary")
        XCTAssertEqual(summary.unreadCount, 18)
        XCTAssertEqual(summary.fromSeq, 41)
        let upload = try Fixture.decode(UploadResponse.self, "upload")
        XCTAssertEqual(upload.width, 2048)
        let error = try Fixture.decode(ErrorEnvelope.self, "error")
        XCTAssertEqual(error.error.code, "sync_reset")
    }

    func testRequestsEncodeSnakeCase() throws {
        func json(_ value: some Encodable) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(RegisterRequest(inviteCode: "9f86d081884c7d65", displayName: "Léa", password: "12345678",
                                                deviceName: "iPhone")),
                       #"{"device_name":"iPhone","display_name":"Léa","invite_code":"9f86d081884c7d65","password":"12345678"}"#)
        XCTAssertEqual(try json(SendMessageRequest(clientId: "c1", kind: "text", body: "Salut", mediaId: nil, replyToId: "m1")),
                       #"{"body":"Salut","client_id":"c1","kind":"text","reply_to_id":"m1"}"#)
        XCTAssertEqual(try json(SendMessageRequest(clientId: "c1", kind: "text", body: "Salut", mediaId: nil,
                                                   replyToId: "m1", locale: "pt-BR")),
                       #"{"body":"Salut","client_id":"c1","kind":"text","locale":"pt-BR","reply_to_id":"m1"}"#)
        XCTAssertEqual(try json(CreateConversationRequest(kind: "group", title: "Famille", memberIds: ["u1"])),
                       #"{"kind":"group","member_ids":["u1"],"title":"Famille"}"#)
        XCTAssertEqual(try json(UpdateProfileRequest(avatar: .remove)), #"{"avatar_media_id":null}"#)
        XCTAssertEqual(try json(UpdateProfileRequest(displayName: "Léa")), #"{"display_name":"Léa"}"#)
        XCTAssertEqual(try json(MuteRequest(mutedUntil: nil)), "{}")
        XCTAssertEqual(try json(PushTokenRequest(apnsToken: "ab12")), #"{"apns_token":"ab12"}"#)
    }

    /// Servers older than « Marquer comme non lu » send no `marked_unread`: not marked.
    func testMarkedUnreadIsOptional() throws {
        let base = #"{"conversation_id":"c","user_id":"u","role":"member","joined_at":"2026-09-30T15:00:00Z","#
            + #""last_read_seq":3,"muted_until":null"#
        XCTAssertFalse(try BijeJSON.decoder().decode(MemberDTO.self, from: Data((base + "}").utf8)).markedUnread)
        XCTAssertTrue(try BijeJSON.decoder().decode(MemberDTO.self, from: Data((base + #","marked_unread":true}"#).utf8)).markedUnread)
        XCTAssertFalse(try Fixture.decode(SyncResponse.self, "sync_snapshot").snapshot?.members.contains(where: \.markedUnread) ?? true)
    }

    /// Servers older than #121 send no `link_preview`; a preview without image keeps the card.
    func testLinkPreviewIsOptional() throws {
        let base = #"{"id":"m","conversation_id":"c","seq":1,"author_id":"u","kind":"text","body":"x","#
            + #""created_at":"2026-09-30T15:00:00Z""#
        let old = try BijeJSON.decoder().decode(MessageDTO.self, from: Data((base + "}").utf8))
        XCTAssertNil(old.linkPreview)
        let explicitNull = try BijeJSON.decoder().decode(MessageDTO.self, from: Data((base + #","link_preview":null}"#).utf8))
        XCTAssertNil(explicitNull.linkPreview)
        let noImage = try BijeJSON.decoder().decode(MessageDTO.self, from: Data((base + #","link_preview":{"url":"https://a.fr","#
            + #""site_name":null,"title":"A","description":null,"image_media_id":null,"image_width":null,"image_height":null}}"#).utf8))
        XCTAssertEqual(noImage.linkPreview?.title, "A")
        XCTAssertNil(noImage.linkPreview?.imageMediaId)
        XCTAssertNil(noImage.linkPreview?.siteName)
    }

    /// A card opens only a web page: `javascript:` and other schemes from a page's tags give no URL.
    func testLinkPreviewWebURLIsHTTPOnly() {
        XCTAssertEqual(LinkPreviewDTO(url: "https://exemple.fr/a").webURL?.absoluteString, "https://exemple.fr/a")
        XCTAssertNotNil(LinkPreviewDTO(url: "HTTP://exemple.fr").webURL)
        XCTAssertNil(LinkPreviewDTO(url: "javascript:alert(1)").webURL)
        XCTAssertNil(LinkPreviewDTO(url: "data:text/html,x").webURL)
        XCTAssertNil(LinkPreviewDTO(url: "httpx://exemple.fr").webURL)
        XCTAssertNil(LinkPreviewDTO(url: "").webURL)
    }
}
