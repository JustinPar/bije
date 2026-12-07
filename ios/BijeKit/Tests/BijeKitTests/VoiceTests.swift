import GRDB
import XCTest
@testable import BijeKit

/// Voice messages (#14) in BijeKit: wire shape, local base, outbox, texts.
final class VoiceTests: XCTestCase {
    // MARK: Texts

    func testDurationRoundsToTheSecond() {
        XCTAssertEqual(Voice.duration(ms: 0), "0:00")
        XCTAssertEqual(Voice.duration(ms: 42_000), "0:42")
        XCTAssertEqual(Voice.duration(ms: 42_499), "0:42")
        XCTAssertEqual(Voice.duration(ms: 42_500), "0:43")
        XCTAssertEqual(Voice.duration(ms: 95_000), "1:35")
        XCTAssertEqual(Voice.duration(ms: 300_000), "5:00")
        XCTAssertEqual(Voice.duration(ms: -600), "0:00")
    }

    func testSendableFromOneSecond() {
        XCTAssertFalse(Voice.isSendable(durationMs: 0))
        XCTAssertFalse(Voice.isSendable(durationMs: 999))
        XCTAssertTrue(Voice.isSendable(durationMs: 1_000))
        XCTAssertEqual(Voice.maxMs, 300_000)
    }

    func testPreviews() {
        XCTAssertEqual(Voice.preview(durationMs: 42_000), "🎤 Message vocal (0:42)")
        XCTAssertEqual(Voice.preview(durationMs: nil), "🎤 Message vocal")
        XCTAssertEqual(Queries.previewText(kind: "voice", body: "", deleted: false, voiceDurationMs: 42_000),
                       "🎤 Message vocal (0:42)")
        XCTAssertEqual(Queries.previewText(kind: "voice", body: "", deleted: true, voiceDurationMs: 42_000),
                       "Message supprimé")
        XCTAssertEqual(ReactionStats.starText(kind: "voice", body: ""), "🎤 Message vocal")
    }

    func testTranscriptStates() {
        XCTAssertEqual(Voice.transcript(nil), .pending)
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 5_000)), .pending)
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 5_000, status: "failed")), .unavailable)
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 5_000, status: "done", transcript: " \n")), .noSpeech)
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 5_000, status: "done", transcript: "Salut")), .text("Salut"))
        let long = VoiceDTO(durationMs: 95_000, status: "done", transcript: "Tout le texte", summary: "En bref")
        XCTAssertEqual(Voice.transcript(long), .summary("En bref", full: "Tout le texte"))
        // The summary failed alone: the whole transcript.
        XCTAssertEqual(Voice.transcript(VoiceDTO(durationMs: 95_000, status: "done", transcript: "Tout le texte")),
                       .text("Tout le texte"))
        // Expired audio, from the server or learnt from a 410: the whole transcript, never the summary.
        var expired = long
        expired.audioExpired = true
        XCTAssertEqual(Voice.transcript(expired), .text("Tout le texte"))
        XCTAssertEqual(Voice.transcript(long, expired: true), .text("Tout le texte"))
        XCTAssertEqual(VoiceTranscript.pending.line, "Transcription…")
        XCTAssertEqual(VoiceTranscript.unavailable.line, "Transcription indisponible")
        XCTAssertEqual(VoiceTranscript.noSpeech.line, "(aucune parole détectée)")
        XCTAssertEqual(Voice.transcript(long).line, "✨ Résumé : En bref")
    }

    func testSpokenLabels() {
        XCTAssertEqual(Voice.spoken(VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut")),
                       "Message vocal, 0:42. Transcription : Salut")
        XCTAssertEqual(Voice.spoken(VoiceDTO(durationMs: 95_000, status: "done", transcript: "Tout", summary: "Bref")),
                       "Message vocal, 1:35. Résumé : Bref")
        XCTAssertEqual(Voice.spoken(VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut", audioExpired: true)),
                       "Message vocal, 0:42, audio expiré. Transcription : Salut")
        XCTAssertEqual(Voice.spoken(VoiceDTO(durationMs: 3_000, status: "failed")),
                       "Message vocal, 0:03. Transcription indisponible")
        XCTAssertEqual(MessageText.accessibilityLabel(
            authorName: "Léa", isMine: false, date: Make.t0, kind: "voice", body: "", deleted: false, status: .sent,
            voice: VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut")).hasSuffix(" : Message vocal, 0:42. Transcription : Salut"), true)
    }

    func testPlaybackStopsWhenItsMessageIsDeleted() {
        var playing = Make.message("v1", in: "g", seq: 1, body: "")
        playing.kind = "voice"
        playing.mediaId = "m1"
        playing.voice = VoiceDTO(durationMs: 42_000)
        let before = [MessageRecord(playing)]
        // Still there, its transcript arrived: playback goes on.
        playing.voice = VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut")
        XCTAssertFalse(Voice.playbackLost(mediaId: "m1", before: before, after: [MessageRecord(playing)]))
        // Left the loaded page only: playback goes on.
        XCTAssertFalse(Voice.playbackLost(mediaId: "m1", before: before, after: []))
        // Another media: not this message's business.
        XCTAssertFalse(Voice.playbackLost(mediaId: "m2", before: before, after: []))
        // Deleted: the server empties it.
        var deleted = playing
        deleted.deletedAt = Make.t0
        deleted.mediaId = nil
        deleted.voice = nil
        XCTAssertTrue(Voice.playbackLost(mediaId: "m1", before: before, after: [MessageRecord(deleted)]))
    }

    func testLocalAlertBody() {
        var message = Make.message("v1", in: "g", seq: 1, body: "", createdAt: Make.t0)
        message.kind = "voice"
        message.voice = VoiceDTO(durationMs: 42_000)
        let content = LocalAlert.content(for: message, me: Make.me, myName: "Moi", memberNames: ["Tom"], authorName: "Tom",
                                         authorIsHuman: true,
                                         conversation: LocalAlert.Conversation(kind: "direct", title: nil, mutedUntil: nil),
                                         now: Make.t0.addingTimeInterval(5))
        XCTAssertEqual(content?.body, "🎤 Message vocal (0:42)")
    }

    // MARK: Wire

    func testMessageDecodesVoiceAndOlderShapes() throws {
        let json = #"{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"voice","body":"","media_id":"a","reply_to_id":null,"client_id":null,"created_at":"2026-10-12T10:00:00Z","edited_at":null,"deleted_at":null,"voice":{"duration_ms":42000,"status":"done","transcript":"Salut","summary":null,"audio_expired":false}}"#
        let dto = try BijeJSON.decoder().decode(MessageDTO.self, from: Data(json.utf8))
        XCTAssertEqual(dto.voice, VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut"))
        // A server that omits audio_expired: false.
        let short = #"{"duration_ms":1000,"status":"pending"}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(VoiceDTO.self, from: Data(short.utf8)).audioExpired, false)
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "message").voice)
    }

    func testMultipartForVoice() {
        let body = MultipartBody(file: Data([0, 1]), purpose: .voice, boundary: "XYZ")
        let text = String(decoding: body.data, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"purpose\"\r\n\r\nvoice\r\n"))
        XCTAssertTrue(text.contains("filename=\"voice.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n"))
    }

    // MARK: Store and outbox

    func testVoiceSurvivesTheStore() throws {
        let store = try Store.inMemory()
        var message = Make.message("v1", in: "g", seq: 1, body: "")
        message.kind = "voice"
        message.voice = VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut", summary: nil)
        try store.applySnapshot(Make.snapshot(messages: [message]), cursor: 1)
        let row = try store.reader.read { db in try MessageRecord.fetchOne(db, key: "v1") }
        XCTAssertEqual(row?.voice, message.voice)
        let items = try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }
        XCTAssertEqual(items.first?.lastMessage?.text, "🎤 Message vocal (0:42)")
    }

    func testUpdatedEventBringsTheTranscript() throws {
        let store = try Store.inMemory()
        var message = Make.message("v1", in: "g", seq: 1, body: "")
        message.kind = "voice"
        message.voice = VoiceDTO(durationMs: 42_000)
        message.editedAt = Make.t0.addingTimeInterval(1)
        try store.applySnapshot(Make.snapshot(messages: [message]), cursor: 10)
        message.voice = VoiceDTO(durationMs: 42_000, status: "done", transcript: "Salut")
        XCTAssertEqual(try store.apply(events: [Make.event(11, .messageUpdated(message), conversation: "g")],
                                       cursor: 11, me: Make.me), .applied)
        let row = try XCTUnwrap(try store.reader.read { db in try MessageRecord.fetchOne(db, key: "v1") })
        XCTAssertEqual(Voice.transcript(row.voice), .text("Salut"))
        XCTAssertEqual(row.editedAt, Make.t0.addingTimeInterval(1), "a transcript is not an edit: the server's edited_at is kept")
    }

    func testVoiceIsUploadedAsVoiceThenSent() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        let clientId = try store.enqueueVoice(conversationId: "g", audio: Data([1, 2, 3]), durationMs: 4_200,
                                              replyToId: nil, authorId: Make.me)
        let pendingRow = try await store.reader.read { db in try MessageRecord.fetchOne(db, key: MessageRecord.localId(clientId: clientId)) }
        let pending = try XCTUnwrap(pendingRow)
        XCTAssertEqual(pending.kind, "voice")
        XCTAssertEqual(pending.voice?.durationMs, 4_200, "the pending bubble shows its length at once")
        let api = FakeAPIClient()
        api.uploadHandler = { data, purpose in
            XCTAssertEqual(purpose, .voice)
            XCTAssertEqual(data, Data([1, 2, 3]))
            return UploadResponse(id: "a1", width: 0, height: 0, size: 3, mime: "audio/mp4", durationMs: 4_180)
        }
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind,
                       body: request.body ?? "", mediaId: request.mediaId, clientId: request.clientId, createdAt: Make.t0,
                       voice: VoiceDTO(durationMs: 4_180))
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.sentRequests.first?.kind, "voice")
        XCTAssertEqual(api.sentRequests.first?.mediaId, "a1")
        XCTAssertEqual(api.sentRequests.first?.body, "")
        let sentRow = try await store.reader.read { db in try MessageRecord.fetchOne(db, key: "s1") }
        let sent = try XCTUnwrap(sentRow)
        XCTAssertEqual(sent.status, .sent)
        XCTAssertEqual(sent.voice?.durationMs, 4_180)
    }

    func testUploadedVoiceIsNotReuploaded() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        try store.enqueueVoice(conversationId: "g", audio: Data([1]), durationMs: 2_000, replyToId: nil, authorId: Make.me)
        let api = FakeAPIClient()
        api.uploadHandler = { _, _ in UploadResponse(id: "a1", width: 0, height: 0, size: 1, mime: "audio/mp4", durationMs: 2_000) }
        api.sendHandler = { _, _ in throw APIError.transport(.notConnectedToInternet) }
        await Outbox(api: api, store: store).flush()
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind, body: "",
                       mediaId: request.mediaId, clientId: request.clientId, createdAt: Make.t0)
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }.count, 1)
        XCTAssertEqual(api.sentRequests.last?.mediaId, "a1")
    }
}
