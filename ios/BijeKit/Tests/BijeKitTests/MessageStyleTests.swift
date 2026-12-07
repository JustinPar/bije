import GRDB
import XCTest
@testable import BijeKit

@MainActor
final class MessageStyleTests: XCTestCase {
    private func user(bubble: String?, text: String?, font: String?) -> UserRecord {
        UserRecord(UserDTO(id: "lea", displayName: "Léa", bubbleColor: bubble, textColor: text, font: font))
    }

    func testOthersStylesCanBeHiddenButNeverMine() {
        let style = MessageStyle.presets[1]
        XCTAssertEqual(MessageStyle.displayed(for: style, isMine: true, showOthers: true), style)
        XCTAssertEqual(MessageStyle.displayed(for: style, isMine: true, showOthers: false), style, "my bubble keeps my style")
        XCTAssertEqual(MessageStyle.displayed(for: style, isMine: false, showOthers: true), style)
        XCTAssertNil(MessageStyle.displayed(for: style, isMine: false, showOthers: false), "default bubble for others")
        XCTAssertNil(MessageStyle.displayed(for: nil, isMine: false, showOthers: true))
    }

    /// Off by default since 2026-10-20: others' bubbles keep the default style unless I show them.
    func testShowOthersStylesIsOffByDefault() {
        XCTAssertFalse(SettingsDTO().showOthersStyles)
    }

    func testPresetsAreReadable() {
        XCTAssertGreaterThanOrEqual(MessageStyle.presets.count, 6)
        for (index, preset) in MessageStyle.presets.enumerated() {
            XCTAssertGreaterThanOrEqual(preset.contrast, Contrast.aaText, "preset \(index)")
        }
    }

    func testStyleFromAUser() {
        XCTAssertNil(MessageStyle(user: user(bubble: nil, text: nil, font: nil)), "no style: default bubbles")
        let style = MessageStyle(user: user(bubble: "#FFD60A", text: "#1C1C1E", font: "serif"))
        XCTAssertEqual(style, MessageStyle(bubble: RGB(hex: "#FFD60A")!, text: RGB(hex: "#1C1C1E")!, typeface: .serif))
        XCTAssertEqual(MessageStyle(user: user(bubble: "#FFD60A", text: "#1C1C1E", font: "comic"))?.typeface, .standard,
                       "an unknown font falls back to the standard one")
    }

    /// A stored pair that is not readable (old data, manual edit) is never drawn.
    func testUnreadableStoredStyleIsIgnored() {
        XCTAssertNil(MessageStyle(user: user(bubble: "#777777", text: "#FFFFFF", font: "default")))
        XCTAssertNil(MessageStyle(user: user(bubble: "#FFD60A", text: "pas une couleur", font: "default")))
    }

    /// Same boundary as the server (`server/src/style.rs`): #767676 on white passes, #777777 does not.
    func testContrastBoundaryMatchesTheServer() {
        XCTAssertTrue(MessageStyle(bubble: RGB(hex: "#767676")!, text: .white).isReadable)
        XCTAssertFalse(MessageStyle(bubble: RGB(hex: "#777777")!, text: .white).isReadable)
    }

    /// The colour picker gives unrounded components; the server checks the stored #RRGGBB. A grey
    /// of 118.6/255 is 4.5036:1 against white as is, but is saved as #777777 (under 4.5:1), so the
    /// app must refuse it too.
    func testContrastIsCheckedOnTheStoredHex() {
        let grey = 118.6 / 255
        let style = MessageStyle(bubble: RGB(red: grey, green: grey, blue: grey), text: .white)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(style.bubble, style.text), Contrast.aaText, "raw pair passes")
        XCTAssertEqual(style.bubble.hex, "#777777")
        XCTAssertFalse(style.isReadable, "the stored pair is refused by the server")
        XCTAssertLessThan(style.contrast, Contrast.aaText)
        let justBelow = 118.4 / 255 // stored as #767676, readable
        XCTAssertTrue(MessageStyle(bubble: RGB(red: justBelow, green: justBelow, blue: justBelow), text: .white).isReadable)
    }

    func testHexRoundTrip() {
        XCTAssertEqual(RGB(hex: "#1f4fff")?.hex, "#1F4FFF")
        XCTAssertEqual(RGB.white.hex, "#FFFFFF")
        XCTAssertEqual(RGB(red: 1.2, green: -0.1, blue: 0.5).hex, "#FF0080", "clamped")
    }

    /// Review Focus 1: a server older than styles sends users without the three keys.
    func testUserWithoutStyleFieldsDecodes() throws {
        let old = #"{"id":"u1","display_name":"Léa","avatar_media_id":null,"kind":"human"}"#
        let user = try BijeJSON.decoder().decode(UserDTO.self, from: Data(old.utf8))
        XCTAssertNil(user.bubbleColor)
        XCTAssertNil(user.textColor)
        XCTAssertNil(user.font)
        let new = ##"{"id":"u1","display_name":"Léa","avatar_media_id":null,"kind":"human","bubble_color":"#FFD60A","text_color":"#1C1C1E","font":"rounded"}"##
        XCTAssertEqual(try BijeJSON.decoder().decode(UserDTO.self, from: Data(new.utf8)).font, "rounded")
    }

    func testStoreKeepsTheStyle() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.users[1].bubbleColor = "#FFD60A"
        snapshot.users[1].textColor = "#1C1C1E"
        snapshot.users[1].font = "rounded"
        try store.applySnapshot(snapshot, cursor: 5)
        let tom = try XCTUnwrap(try store.reader.read { db in try Queries.user(db, id: "tom") })
        XCTAssertEqual(MessageStyle(user: tom)?.typeface, .rounded)
    }

    func testProfileRequestEncodesTheMessageStyle() throws {
        let style = MessageStyle(bubble: RGB(hex: "#1F4FFF")!, text: .white, typeface: .rounded)
        let set = try BijeJSON.encoder().encode(UpdateProfileRequest(messageStyle: .set(style)))
        XCTAssertEqual(String(decoding: set, as: UTF8.self),
                       ##"{"message_style":{"bubble_color":"#1F4FFF","font":"rounded","text_color":"#FFFFFF"}}"##)
        let reset = try BijeJSON.encoder().encode(UpdateProfileRequest(messageStyle: .reset))
        XCTAssertEqual(String(decoding: reset, as: UTF8.self), #"{"message_style":null}"#)
        let name = try BijeJSON.encoder().encode(UpdateProfileRequest(displayName: "Léa"))
        XCTAssertEqual(String(decoding: name, as: UTF8.self), #"{"display_name":"Léa"}"#, "absent when unchanged")
    }

    private func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    func testSettingAMessageStyleStoresTheServerAnswer() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.profileHandler = { _ in
            UserDTO(id: Make.me, displayName: "Moi", bubbleColor: "#FFD60A", textColor: "#1C1C1E", font: "rounded")
        }
        let live = makeLive(store: store, api: api)
        let style = MessageStyle(bubble: RGB(hex: "#FFD60A")!, text: RGB(hex: "#1C1C1E")!, typeface: .rounded)
        try await live.setMessageStyle(style)
        XCTAssertEqual(api.profileRequests.last?.messageStyle, .set(style))
        let stored = try await store.reader.read { db in try Queries.user(db, id: Make.me) }
        let me = try XCTUnwrap(stored)
        XCTAssertEqual(MessageStyle(user: me), style)
        live.stop()
    }

    func testResettingTheMessageStyleSendsNull() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        let live = makeLive(store: store, api: api)
        try await live.setMessageStyle(nil)
        XCTAssertEqual(api.profileRequests.last?.messageStyle, .reset)
        live.stop()
    }

    /// Review Focus 1: an older server ignores `message_style` and answers a user without style.
    func testAServerWithoutMessageStylesIsReported() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let live = makeLive(store: store, api: FakeAPIClient())
        do {
            try await live.setMessageStyle(MessageStyle.presets[1])
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .messageStyle)
            XCTAssertEqual(UserFacingError.message(for: error),
                           "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        }
        live.stop()
    }

    /// The server refuses an unreadable pair with 400 and a malformed object with 422, both `bad_request`.
    func testARefusedStyleHasOneFrenchMessage() {
        let expected = "Ces couleurs ne sont pas assez lisibles ensemble. Choisis-en d'autres."
        for status in [400, 422] {
            let error = APIError.http(status: status, code: "bad_request", message: "refused")
            XCTAssertEqual(UserFacingError.messageStyleMessage(for: error), expected, "status \(status)")
        }
        XCTAssertEqual(UserFacingError.messageStyleMessage(for: FeatureUnavailable.messageStyle),
                       "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        XCTAssertEqual(UserFacingError.messageStyleMessage(for: APIError.transport(.notConnectedToInternet)),
                       "Pas de connexion au serveur.")
    }
}
