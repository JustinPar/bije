import XCTest
@testable import BijeKit

final class InviteAndValidationTests: XCTestCase {
    func testInviteAcceptsLinkOrBareCode() {
        XCTAssertEqual(InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d65"), "9f86d081884c7d65")
        XCTAssertEqual(InviteCode.parse("  http://localhost:8080/invite/9F86D081884C7D65/\n"), "9f86d081884c7d65")
        XCTAssertEqual(InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d65?ref=sms#x"), "9f86d081884c7d65")
        XCTAssertEqual(InviteCode.parse("9f86d081884c7d65"), "9f86d081884c7d65")
        XCTAssertEqual(InviteCode.parse("Rejoins-moi : https://bije.example.org/invite/9f86d081884c7d65"), "9f86d081884c7d65")
        XCTAssertEqual(InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d65 à ce soir"), "9f86d081884c7d65")
    }

    func testInviteAcceptsLinkFollowedByPunctuation() {
        let link = "https://bije.example.org/invite/9f86d081884c7d65"
        for suffix in [".", "!", ")", " »", "»", ",", "\n"] {
            XCTAssertEqual(InviteCode.parse("Rejoins-nous : " + link + suffix + " Bises"), "9f86d081884c7d65",
                           "suffix \(suffix.debugDescription)")
        }
        XCTAssertEqual(InviteCode.parse("(" + link + ")"), "9f86d081884c7d65")
        XCTAssertEqual(InviteCode.parse("« " + link + " »"), "9f86d081884c7d65")
        XCTAssertEqual(InviteCode.parse("9f86d081884c7d65."), "9f86d081884c7d65")
    }

    func testInviteRejectsAHexRunThatIsNotExactly16() {
        XCTAssertNil(InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d65a"), "17 hex")
        XCTAssertNil(InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d6."), "15 hex")
        XCTAssertNil(InviteCode.parse("9f86d081884c7d65a"), "17 hex bare")
    }

    func testInviteRejectsAnythingElse() {
        XCTAssertNil(InviteCode.parse(""))
        XCTAssertNil(InviteCode.parse("9f86d081884c7d6"), "15 chars")
        XCTAssertNil(InviteCode.parse("9f86d081884c7d6z"), "not hex")
        XCTAssertNil(InviteCode.parse("https://bije.example.org/"))
    }

    /// The full link carries the server (#5): `https://<serveur>/invite/<code>` is all a new member needs.
    func testInviteLinkGivesTheServer() {
        let code = "9f86d081884c7d65"
        let cases: [(String, String)] = [
            ("https://bije.example.org/invite/\(code)", "https://bije.example.org"),
            ("http://bije.example.org/invite/\(code)", "http://bije.example.org"),
            ("http://localhost:8080/invite/\(code)", "http://localhost:8080"),
            ("https://bije.example.org:8443/invite/\(code)", "https://bije.example.org:8443"),
            ("bije.example.org/invite/\(code)", "https://bije.example.org"),
            ("bije.example.org:8443/invite/\(code)", "https://bije.example.org:8443"),
            ("https://bije.example.org/invite/\(code)/", "https://bije.example.org"),
            ("https://bije.example.org//invite/\(code)", "https://bije.example.org"),
            ("  https://bije.example.org/invite/\(code) \n", "https://bije.example.org"),
            ("https://bije.example.org/INVITE/\(code.uppercased())", "https://bije.example.org"),
            ("Rejoins-moi : https://bije.example.org/invite/\(code). Bises", "https://bije.example.org"),
            ("(https://bije.example.org/invite/\(code))", "https://bije.example.org"),
            ("« https://bije.example.org/invite/\(code) »", "https://bije.example.org"),
            ("Rejoins-moi:https://bije.example.org/invite/\(code)", "https://bije.example.org"),
            ("Rejoins-moi:bije.example.org/invite/\(code)", "https://bije.example.org"),
            ("Rejoins-moi : bije.example.org:8443/invite/\(code)", "https://bije.example.org:8443"),
            ("HTTPS://Bije.Example.ORG/invite/\(code)", "https://bije.example.org"),
        ]
        for (input, server) in cases {
            XCTAssertEqual(InviteCode.serverURL(input)?.absoluteString, server, input.debugDescription)
            XCTAssertEqual(InviteCode.parse(input), code, input.debugDescription)
        }
    }

    /// A bare code says nothing of the server: the « Adresse du serveur » field is then required.
    func testBareCodeOrBadLinkGivesNoServer() {
        XCTAssertNil(InviteCode.serverURL("9f86d081884c7d65"))
        XCTAssertNil(InviteCode.serverURL("  9f86d081884c7d65  "))
        XCTAssertNil(InviteCode.serverURL(""))
        XCTAssertNil(InviteCode.serverURL("/invite/9f86d081884c7d65"), "no host")
        XCTAssertNil(InviteCode.serverURL("ftp://bije.example.org/invite/9f86d081884c7d65"), "other scheme")
        XCTAssertNil(InviteCode.serverURL("https://bije.example.org/invite/9f86d081884c7d6"), "no valid code")
    }

    /// A crafted link gives no server (the field is then left alone): credentials or a path before `/invite/`.
    func testCraftedLinkGivesNoServer() {
        let code = "9f86d081884c7d65"
        XCTAssertNil(InviteCode.serverURL("https://bije.example.org@evil.example/invite/\(code)"))
        XCTAssertNil(InviteCode.serverURL("https://a.b@evil.example/invite/\(code)"))
        XCTAssertNil(InviteCode.serverURL("https://evil.example/https://bije.example.org/x/invite/\(code)"),
                     "the last scheme starts the link, and its path is refused")
        XCTAssertNil(InviteCode.serverURL("https://evil.example/bije/invite/\(code)"))
    }

    func testDisplayNameAndPasswordRules() {
        XCTAssertNil(OnboardingValidation.displayNameError("Léa"))
        XCTAssertNotNil(OnboardingValidation.displayNameError("   "))
        XCTAssertNotNil(OnboardingValidation.displayNameError("lea@home"))
        XCTAssertNotNil(OnboardingValidation.displayNameError(String(repeating: "é", count: 41)))
        XCTAssertNil(OnboardingValidation.displayNameError(String(repeating: "é", count: 40)))
        XCTAssertNotNil(OnboardingValidation.passwordError("1234567"))
        XCTAssertNil(OnboardingValidation.passwordError("12345678"))
    }

    func testFrenchErrorMessages() {
        XCTAssertEqual(UserFacingError.message(for: APIError.http(status: 400, code: "invalid_invite", message: "x")),
                       "Ce code d'invitation n'est pas valide ou a expiré.")
        XCTAssertEqual(UserFacingError.message(for: APIError.transport(.notConnectedToInternet)), "Pas de connexion au serveur.")
        XCTAssertEqual(UserFacingError.registrationMessage(for: APIError.http(status: 400, code: "bad_request", message: "")),
                       "Ce nom est déjà pris. Choisis-en un autre.")
        XCTAssertEqual(UserFacingError.message(for: APIError.http(status: 413, code: "media_too_large", message: "")),
                       "Photo trop lourde (20 Mo maximum).")
        XCTAssertEqual(UserFacingError.message(for: OnboardingError.invalidServerURL), "Adresse du serveur invalide.")
        XCTAssertEqual(UserFacingError.message(for: OnboardingError.missingServerURL),
                       "Indique l'adresse de ton serveur Bije.")
    }
}
