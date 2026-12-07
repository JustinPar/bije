import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BijeKit

/// Issue #27: a group's own photo (same rights as renaming the group).
@MainActor
final class GroupPhotoTests: XCTestCase {
    // MARK: Wire

    func testConversationDecodesWithAndWithoutTheKey() throws {
        let decoder = BijeJSON.decoder()
        let withPhoto = #"{"id":"g","kind":"group","title":"Famille","avatar_media_id":"p1","last_seq":3,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertEqual(try decoder.decode(ConversationDTO.self, from: Data(withPhoto.utf8)).avatarMediaId, "p1")
        let removed = #"{"id":"g","kind":"group","title":"Famille","avatar_media_id":null,"last_seq":3,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertNil(try decoder.decode(ConversationDTO.self, from: Data(removed.utf8)).avatarMediaId)
        let missing = #"{"id":"g","kind":"group","title":"Famille","last_seq":3,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertNil(try decoder.decode(ConversationDTO.self, from: Data(missing.utf8)).avatarMediaId, "missing key: no photo")
    }

    func testUpdateRequestSendsOnlyWhatChanges() throws {
        func json(_ value: UpdateConversationRequest) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(UpdateConversationRequest(title: "Vacances")), #"{"title":"Vacances"}"#,
                       "a rename leaves the photo alone")
        XCTAssertEqual(try json(UpdateConversationRequest(avatar: .set("p1"))), #"{"avatar_media_id":"p1"}"#)
        XCTAssertEqual(try json(UpdateConversationRequest(avatar: .remove)), #"{"avatar_media_id":null}"#)
    }

    // MARK: Store

    func testGroupPhotoRoundTripsThroughTheStore() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.conversations[0].avatarMediaId = "p1"
        try store.applySnapshot(snapshot, cursor: 5)
        XCTAssertEqual(try details(store)?.avatarMediaId, "p1")
        let listed = try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }
        XCTAssertEqual(listed.first?.avatarMediaId, "p1", "the list row shows the group's photo")

        var changed = Make.conversation("g")
        changed.avatarMediaId = "p2"
        _ = try store.apply(events: [Make.event(6, .conversationUpdated(ConversationBundle(conversation: changed)),
                                                conversation: "g")], cursor: 6, me: Make.me)
        XCTAssertEqual(try details(store)?.avatarMediaId, "p2", "conversation.updated brings the new photo")

        changed.avatarMediaId = nil
        _ = try store.apply(events: [Make.event(7, .conversationUpdated(ConversationBundle(conversation: changed)),
                                                conversation: "g")], cursor: 7, me: Make.me)
        XCTAssertNil(try details(store)?.avatarMediaId, "removed: back to the group icon")
    }

    // MARK: Rights

    func testOnlyGroupAdminsEditTheGroup() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.conversations.append(Make.conversation("d", kind: "direct"))
        snapshot.members += [Make.member("d", Make.me), Make.member("d", "tom")]
        try store.applySnapshot(snapshot, cursor: 5)
        XCTAssertEqual(try details(store)?.canEditGroup, true, "admin of a group")
        XCTAssertEqual(try details(store, "d")?.canEditGroup, false, "a direct conversation has no group photo")

        var asMember = Make.snapshot()
        asMember.members = [Make.member("g", Make.me), Make.member("g", "tom", role: "admin")]
        try store.applySnapshot(asMember, cursor: 6)
        XCTAssertEqual(try details(store)?.canEditGroup, false, "a plain member, like for renaming")
    }

    // MARK: Session

    func testSettingTheGroupPhotoUploadsAnAvatarThenPatches() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.uploadHandler = { _, _ in UploadResponse(id: "p1", width: 200, height: 200, size: 10) }
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            if case .set(let media) = request.avatar { conversation.avatarMediaId = media }
            return conversation
        }
        let live = makeLive(store: store, api: api)
        try await live.setGroupPhoto(conversationId: "g", try png())
        XCTAssertTrue(api.calls.contains("upload:avatar"), "uploaded like a profile photo (square thumb)")
        XCTAssertEqual(api.conversationRequests.last?.0, "g")
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(avatar: .set("p1")))

        try await live.removeGroupPhoto(conversationId: "g")
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(avatar: .remove, avatarEmoji: .remove),
                       "removes whichever of the photo and the emoji is set")
        live.stop()
    }

    /// A server that ignores `avatar_media_id` answers without the photo: « not supported yet ».
    func testAServerWithoutGroupPhotosIsReported() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.uploadHandler = { _, _ in UploadResponse(id: "p1", width: 200, height: 200, size: 10) }
        let live = makeLive(store: store, api: api)
        do {
            try await live.setGroupPhoto(conversationId: "g", try png())
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .groupPhoto)
            XCTAssertEqual(UserFacingError.message(for: error),
                           "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        }
        live.stop()
    }

    // MARK: Helpers

    private func details(_ store: Store, _ id: String = "g") throws -> ConversationDetails? {
        try store.reader.read { db in try Queries.conversationDetails(db, conversationId: id, me: Make.me) }
    }

    private func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    /// A small opaque PNG that `ImagePreparer` accepts.
    private func png() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
