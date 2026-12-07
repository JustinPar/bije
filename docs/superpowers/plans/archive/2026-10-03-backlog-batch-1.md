# Backlog batch 1 (10 features) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the six small iOS ideas and the three medium server + iOS ideas of `docs/backlog.md`, plus @mentions: jump-to-latest button, tap a quote to reach the original, « non lus » separator, per-author name colours, bold/italic in bubbles, any emoji as a reaction, « X a rejoint la conversation », personal conversation folders, a per-user message style, and « @ » mentions of members (suggestions, highlight, push through mute).

**Architecture:** Every rule that can be tested lives in `ios/BijeKit` (pure presentation structs, GRDB queries, sync) and is covered by `swift test`; the SwiftUI views only wire those rules. Server changes are additive (new migrations add tables/columns, new routes, one new private event type) and keep the existing wire shapes, so old apps keep working against the new server and new apps degrade gracefully against an old one. Server tasks come before the iOS tasks that consume them.

**Tech Stack:** Rust (axum 0.8, sqlx 0.8 / Postgres, serde), Swift 6 toolchain in language mode 5, SwiftUI (iOS 17 target, iOS 27 SDK), GRDB 7, XcodeGen, XCTest.

**Spec:** `docs/superpowers/specs/2026-09-30-bijsender-design.md` (sections 4, 5, 6, 7, 8, 10) and `docs/backlog.md` (the nine ideas, « Petites » and « Moyennes »), plus the @mentions request (feature 10, below). Wire contract: `docs/superpowers/research/2026-09-30-server-api.md`, updated by the server tasks below.

## Global Constraints

- Code, identifiers and commit messages in English; every user-facing string in French (tutoiement). Commits follow `type: subject` and end with the line `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Stage files by path, never `git add -A` (other agents keep uncommitted files in the tree).
- Server migrations are additive only: new tables, nullable columns, indexes. No `DROP`, no `RENAME` (`deploy/README.md`, « Migrations et retour arrière »): the previous binary must still run on the new schema after a rollback.
- iOS GRDB migrations are additive too: register a new named migration after `"v1"`, never edit an existing one.
- Every push to `main` deploys (server: GitHub Actions + autodeploy; iOS: Xcode Cloud to TestFlight). Each task must leave `main` releasable on its own.
- Mixed versions must keep working, in both directions: an old app on the new server (unknown event types are ignored, unknown JSON keys are ignored, a `system` message is drawn as an ordinary bubble), and a new app on an old server (a 404 on a new route hides the feature, a missing field means « not supported »).
- Unread rule unchanged everywhere: unread = `last_seq - last_read_seq` (server badge, iOS list, summary gate).
- Server checks: `cd server && cargo test` (needs Postgres; `TEST_DATABASE_URL`, default `postgres://localhost/postgres`) and `cargo clippy --all-targets -- -D warnings`.
- iOS checks: `cd ios/BijeKit && swift test`; app build: `cd ios && xcodegen generate && xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build` (run `xcodegen generate` after adding any file).
- **Dependency on the context-menu fix.** Another agent is moving the row flip of `ios/Bije/Screens/ConversationView.swift` inside the context-menu host (each row child flipped on its own, the bubble flipped before `.contextMenu`, the row `VStack` unflipped so its first child is drawn lowest). Tasks 4, 5, 6, 7, 9 and 17 edit that file: start them only once that fix is committed on the branch (it is, as commit `9a8440b` « keep the row flip inside the context-menu host », when this plan was written) and the file has no uncommitted change. Every snippet below assumes that layout and keeps it: new row decorations are separate children of the row `VStack`, each with its own `.scaleEffect(x: 1, y: -1)`, and nothing is ever flipped around a view that carries `.contextMenu`.
- The server has no history route: the app can only scroll to or count messages present in the local cache.

### Design decisions (made here)

- **Markdown:** a small in-house parser (`InlineMarkdown`) for `**gras**`, `__italique__`, `*italique*`, `_italique_` only, delimiters at word boundaries. Rationale: `AttributedString(markdown:)` also eats backslashes, backticks and link syntax, and treats `__x__` as bold, while the request is `__italique__` and « no lost character ».
- **Reactions:** the server limit goes from 8 to 16 Unicode scalars plus a control-character ban, and stays a « short string », not an emoji check. Rationale: the longest common emoji (kiss with two skin tones) has 10 scalars; checking « is an emoji » needs Unicode tables the server does not have, and the app only sends single emoji.
- **Unread separator:** computed from my `last_read_seq` read on the first store value when the screen opens, frozen for the visit, shown only when every unread message is loaded; no automatic scroll to it. Rationale: a separator at the top of a partial page would be wrong, and an automatic jump would fight the summary gate's read hold.
- **System message « X a rejoint la conversation »:** posted by the server only when an admin adds a member to an existing group (not at group creation), author = the new member, `kind = "system"`, plain French `body`. No push. It **counts** as one unread for the other members (the `last_seq - last_read_seq` rule shared by the server badge, the app and older app versions stays intact); the newcomer and the admin who added them have it marked read only if they had read everything before it (older unread stays unread). It cannot be edited or deleted.
- **Folders:** per-user tables `folders` and `folder_items` (one folder per conversation per user, a conversation with no row is « Sans dossier »). Changes emit a private `folders.changed` event with an empty payload, delivered only to that user through a new nullable `events.user_id` column; the app then refetches `GET /folders`. Rationale: a rolled-back server ignores `events.user_id` and would broadcast the event, so the payload carries no folder data.
- **Message style:** three nullable columns on `users` (`bubble_color`, `text_color` as `#RRGGBB`, `font` in `default|rounded|serif|monospaced`), set with `PATCH /users/me {"message_style": {...} | null}`, synced through the existing `user.updated` event and `UserDto`. Bubble and text colours are absolute (same in light and dark mode) and must have a WCAG contrast ≥ 4.5, checked by the server and by the app; an unreadable stored pair is drawn with the default style.
- **Author colours:** 8 colour pairs (light/dark), FNV-1a hash of the user id modulo 8, AA (4.5:1) on the screen background in both modes.
- **@mentions:** the composer inserts the plain text `@<display name>`; nothing is stored or added to the wire. The server reads mentions from the text at send time against the conversation's member names, with the word-boundary rule of `@ia` (now shared in `server/src/mentions.rs`) and the longest name winning (`@Marie Claire` is not `@Marie`); the app highlights with the same rule against the current member names. Rationale: display names are unique ignoring case, spaces and accents work as typed, old apps see ordinary text, and no migration is needed; the cost is that a renamed member's old mentions stop being highlighted. A mentioned member is pushed even when the conversation is muted, with the title « X te mentionne dans G »; a device active on the WebSocket still gets no push (it sees the message live). `@ia` is unchanged.

## Review Focus

1. **Mixed versions.** An old server answering 404 to `GET /folders` must not fail the sync and must hide folders; an old server ignoring `message_style` must produce a clear French error, not a silent no-op; an old app must keep syncing when it receives `folders.changed` and `system` messages. Pinned by Task 11 (`testOldServerWithoutFoldersHidesThemAndSyncStillSucceeds`), Task 14 (`testAServerWithoutMessageStylesIsReported`, `testUserWithoutStyleFieldsDecodes`), Task 8 (old-app rendering is the plain `body`).
2. **Ordinary text that looks like Markdown** (snake_case, `2 * 3 * 4`, URLs with `_` or `*`, an unclosed `**`, Windows paths, lists starting with `* `) must keep every character and stay unstyled. Pinned by Task 3 (`testPlainTextNeverLosesCharacters`).
3. **More unread messages than the loaded page**, or my own messages interleaved with the unread ones: the « non lus » bar must never sit in the wrong place. Pinned by Task 6 (`testNoSeparatorUntilEveryUnreadMessageIsLoaded`, `testMyOwnMessagesAreNeverUnread`).
4. **An admin with unread messages adds someone**: the admin's older unread messages stay unread, the newcomer starts at zero, nobody gets a push. Pinned by Task 8 (`adding_a_member_posts_a_discreet_system_message`).
5. **Folder privacy**: another user never receives my folder events, and cannot read, rename, delete or fill my folders (404, so ids cannot be probed). Pinned by Task 10 (`folders_are_private`).

---

### Task 1: Server — accept any single emoji as a reaction

**Files:**
- Modify: `server/src/messages.rs` (`MAX_EMOJI_CHARS`, `validate_emoji`, unit test `emoji_validation`)
- Test: `server/tests/messages_test.rs` (new test)
- Modify: `docs/superpowers/research/2026-09-30-server-api.md` (reaction route)

**Interfaces:**
- Produces: `PUT|DELETE /messages/{id}/reactions/{emoji}` accept 1 to 16 Unicode scalars, no whitespace, no control character. Task 7 relies on `EmojiInput.maxScalars == 16` matching this.

- [ ] **Step 1: Write the failing tests**

In `server/src/messages.rs`, replace the unit test `emoji_validation` with:

```rust
    #[test]
    fn emoji_validation() {
        assert!(validate_emoji("👍").is_ok());
        assert!(validate_emoji("\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}").is_ok()); // family, 5 scalars
        // Kiss with two skin tones: 10 scalars, the longest common emoji.
        assert!(validate_emoji("\u{1F469}\u{1F3FB}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F48B}\u{200D}\u{1F468}\u{1F3FC}").is_ok());
        // Scotland flag (tag sequence, 7 scalars) and a keycap (3 scalars).
        assert!(validate_emoji("\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}").is_ok());
        assert!(validate_emoji("1\u{FE0F}\u{20E3}").is_ok());
        assert!(validate_emoji("").is_err());
        assert!(validate_emoji("a b").is_err());
        assert!(validate_emoji("\u{7}").is_err());
        assert!(validate_emoji(&"x".repeat(17)).is_err());
    }
```

Append to `server/tests/messages_test.rs`:

```rust
#[tokio::test]
async fn reactions_accept_long_emoji_sequences() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let m = app.send_text(&alice, conv, "bisous").await;
    let id = m["id"].as_str().unwrap();
    let kiss = "\u{1F469}\u{1F3FB}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F48B}\u{200D}\u{1F468}\u{1F3FC}";
    let c0 = app.cursor(&alice).await;

    let resp = app.auth_put(&bob, &format!("/messages/{id}/reactions/{kiss}")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let events = app.events_since(&alice, c0).await;
    assert_eq!(events[0]["type"], "reaction.set");
    assert_eq!(events[0]["payload"]["emoji"], kiss);
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd server && cargo test emoji_validation && cargo test --test messages_test reactions_accept_long_emoji_sequences`
Expected: `emoji_validation` FAILS on the kiss assertion (10 scalars > 8); the integration test FAILS with `left: 400, right: 204`.

- [ ] **Step 3: Implement**

In `server/src/messages.rs`:

```rust
/// Unicode scalars in a reaction. 16 covers every emoji in common use (the longest, a kiss with two
/// skin tones, has 10); the app only sends single emoji, the server only bounds the string.
pub const MAX_EMOJI_CHARS: usize = 16;
```

and

```rust
fn validate_emoji(emoji: &str) -> AppResult<()> {
    let n = emoji.chars().count();
    if n == 0 || n > MAX_EMOJI_CHARS || emoji.chars().any(|c| c.is_whitespace() || c.is_control()) {
        return Err(AppError::bad_request("invalid emoji"));
    }
    Ok(())
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: all green (the existing `"x".repeat(20)` rejection in `reactions_set_and_unset_once` still holds).

- [ ] **Step 5: Update the contract**

In `docs/superpowers/research/2026-09-30-server-api.md`, section `PUT /messages/{id}/reactions/{emoji}`, replace the validation sentence with:

```markdown
`{emoji}` is a URL-path-encoded UTF-8 string. Validation: 1..=16 Unicode scalar values (chars), no whitespace and no control characters; nothing else (it is not checked to be an emoji). Every emoji in common use fits (a kiss with two skin tones is 10 scalars, a subdivision flag 7).
```

- [ ] **Step 6: Commit**

```bash
git add server/src/messages.rs server/tests/messages_test.rs docs/superpowers/research/2026-09-30-server-api.md
git commit -m "feat(server): accept reactions up to 16 scalars (any single emoji)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: iOS — stable colour per author name in groups

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/AuthorColor.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/AuthorColorTests.swift`
- Modify: `ios/Bije/Design/Theme.swift` (colour helpers), `ios/Bije/Design/MessageBubble.swift` (author name)

**Interfaces:**
- Produces: `AuthorColor.palette: [AuthorColor.Pair]`, `AuthorColor.index(for: String) -> Int`, `AuthorColor.pair(for: String) -> Pair` (`Pair.light`, `Pair.dark`: `RGB`); app-side `Theme.Palette.author(_ userId: String) -> Color`, `Color.init(_ rgb: RGB)`, `UIColor.init(_ rgb: RGB)` (Task 15 reuses `Color(_ rgb:)`).

- [ ] **Step 1: Write the failing test**

`ios/BijeKit/Tests/BijeKitTests/AuthorColorTests.swift`:

```swift
import XCTest
@testable import BijeKit

final class AuthorColorTests: XCTestCase {
    /// FNV-1a (32 bit) of the UTF-8 id, modulo 8. Pinned: a refactor must not reshuffle everyone's colour.
    func testIndexIsStableAndPinned() {
        XCTAssertEqual(AuthorColor.index(for: "00000000-0000-4000-8000-000000000001"), 2)
        XCTAssertEqual(AuthorColor.index(for: "tom"), 3)
        XCTAssertEqual(AuthorColor.index(for: "lea"), 1)
        XCTAssertEqual(AuthorColor.index(for: "me"), 7)
        XCTAssertEqual(AuthorColor.index(for: "TOM"), AuthorColor.index(for: "tom"), "ids compare case-insensitively")
    }

    func testIdsSpreadOverTheWholePalette() {
        let ids = (0..<50).map { String(format: "%08lx-0000-4000-8000-%012lx", $0, $0 * 7919) }
        XCTAssertEqual(Set(ids.map(AuthorColor.index(for:))).count, AuthorColor.palette.count)
    }

    /// Names are drawn on the screen background: white in light mode, black in dark mode.
    func testEveryColourIsAATextOnTheScreenBackground() {
        for (index, pair) in AuthorColor.palette.enumerated() {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(pair.light, .white), Contrast.aaText, "light \(index)")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(pair.dark, .black), Contrast.aaText, "dark \(index)")
        }
    }
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd ios/BijeKit && swift test --filter AuthorColorTests`
Expected: build error `cannot find 'AuthorColor' in scope`.

- [ ] **Step 3: Implement**

`ios/BijeKit/Sources/BijeKit/Presentation/AuthorColor.swift`:

```swift
import Foundation

/// Colour of an author's name in group conversations: stable per user (derived from the id, the same
/// on every device), one of 8 pairs readable as text on the screen background (light: on white,
/// dark: on black, WCAG AA, checked by AuthorColorTests).
public enum AuthorColor {
    public struct Pair: Equatable, Sendable {
        public let light: RGB
        public let dark: RGB
    }

    public static let palette: [Pair] = [
        pair("#C62828", "#FF8A80"),   // red
        pair("#B45309", "#FFB74D"),   // orange
        pair("#2E7D32", "#81C784"),   // green
        pair("#00796B", "#4DB6AC"),   // teal
        pair("#1565C0", "#64B5F6"),   // blue
        pair("#4527A0", "#9FA8DA"),   // indigo
        pair("#8E24AA", "#CE93D8"),   // purple
        pair("#AD1457", "#F48FB1"),   // pink
    ]

    /// FNV-1a 32-bit hash of the lowercased id, modulo the palette size. Not `hashValue`, which
    /// changes at every launch.
    public static func index(for userId: String) -> Int {
        var hash: UInt32 = 2_166_136_261
        for byte in userId.lowercased().utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return Int(hash % UInt32(palette.count))
    }

    public static func pair(for userId: String) -> Pair { palette[index(for: userId)] }

    private static func pair(_ light: String, _ dark: String) -> Pair {
        guard let light = RGB(hex: light), let dark = RGB(hex: dark) else { preconditionFailure("bad palette hex") }
        return Pair(light: light, dark: dark)
    }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd ios/BijeKit && swift test --filter AuthorColorTests`
Expected: 3 tests pass.

- [ ] **Step 5: Use it in the app**

In `ios/Bije/Design/Theme.swift`, add `import BijeKit` under `import SwiftUI`, and append at the end of the file:

```swift
extension Theme.Palette {
    /// Stable per-person colour of author names in groups (AuthorColorTests checks AA on the screen
    /// background in both modes).
    static func author(_ userId: String) -> Color {
        let pair = AuthorColor.pair(for: userId)
        return Color(uiColor: UIColor { traits in
            UIColor(traits.userInterfaceStyle == .dark ? pair.dark : pair.light)
        })
    }
}

extension UIColor {
    convenience init(_ rgb: RGB) {
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
}

extension Color {
    init(_ rgb: RGB) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}
```

In `ios/Bije/Design/MessageBubble.swift`, in `body`, replace

```swift
                        Text(row.author?.displayName ?? "?").font(Theme.Typography.author).foregroundStyle(.secondary)
```

with

```swift
                        Text(row.author?.displayName ?? "?").font(Theme.Typography.author)
                            .foregroundStyle(Theme.Palette.author(message.authorId))
```

- [ ] **Step 6: Build and check**

Run: `cd ios && xcodegen generate && xcodebuild -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build`
Expected: `** BUILD SUCCEEDED **`. In the « Bubbles » preview of `MessageBubble.swift`, Léa (palette index 1, orange) and ia (index 2, green) have different, stable name colours in light and dark mode.

- [ ] **Step 7: Commit**

```bash
git add ios/BijeKit/Sources/BijeKit/Presentation/AuthorColor.swift ios/BijeKit/Tests/BijeKitTests/AuthorColorTests.swift ios/Bije/Design/Theme.swift ios/Bije/Design/MessageBubble.swift
git commit -m "feat(ios): stable per-author name colour in groups

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: iOS — bold and italic in bubbles

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/InlineMarkdown.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/InlineMarkdownTests.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Queries.swift` (`previewText`), `ios/Bije/Design/MessageBubble.swift` (`content`)

**Interfaces:**
- Produces: `InlineMarkdown.spans(_:) -> [InlineMarkdown.Span]`, `InlineMarkdown.plainText(_:) -> String`, `InlineMarkdown.attributed(_:) -> AttributedString`. `Queries.previewText` now returns the text without markers (list, reply quotes, VoiceOver). Task 15 reuses `InlineMarkdown.attributed` in the style preview.

- [ ] **Step 1: Write the failing tests**

`ios/BijeKit/Tests/BijeKitTests/InlineMarkdownTests.swift`:

```swift
import XCTest
@testable import BijeKit

final class InlineMarkdownTests: XCTestCase {
    private typealias S = InlineMarkdown.Span

    func testBoldAndItalicMarkers() {
        XCTAssertEqual(InlineMarkdown.spans("**gras**"), [S("gras", bold: true)])
        XCTAssertEqual(InlineMarkdown.spans("__italique__"), [S("italique", italic: true)])
        XCTAssertEqual(InlineMarkdown.spans("un *mot* et _un autre_ !"),
                       [S("un "), S("mot", italic: true), S(" et "), S("un autre", italic: true), S(" !")])
        XCTAssertEqual(InlineMarkdown.spans("**gras _et italique_**"),
                       [S("gras ", bold: true), S("et italique", bold: true, italic: true)])
        XCTAssertEqual(InlineMarkdown.spans("(**oui**)"), [S("("), S("oui", bold: true), S(")")])
    }

    /// Review Focus 2: ordinary text keeps every character and gets no style.
    func testPlainTextNeverLosesCharacters() {
        let samples = [
            "snake_case_word", "file_name.txt", "2 * 3 * 4 = 24", "prix : 5*", "a ** b", "**pas fermé",
            "_a_b", "*x\ny*", "****", "https://exemple.fr/a_b_c?d=*e*f", "C:\\dossier\\fichier",
            "`code` [lien](https://x.fr) # titre", "👍 _", "* liste\n* encore", "",
        ]
        for sample in samples {
            XCTAssertEqual(InlineMarkdown.plainText(sample), sample, sample)
            XCTAssertTrue(InlineMarkdown.spans(sample).allSatisfy { !$0.bold && !$0.italic }, sample)
        }
    }

    func testAttributedStringCarriesThePresentationIntents() {
        let text = InlineMarkdown.attributed("salut **toi** _là_")
        XCTAssertEqual(String(text.characters), "salut toi là")
        let runs = text.runs.map { (String(text[$0.range].characters), $0.inlinePresentationIntent) }
        XCTAssertEqual(runs.map(\.0), ["salut ", "toi", " ", "là"])
        XCTAssertNil(runs[0].1)
        XCTAssertEqual(runs[1].1, .stronglyEmphasized)
        XCTAssertEqual(runs[3].1, .emphasized)
    }

    func testPreviewTextDropsTheMarkers() {
        XCTAssertEqual(Queries.previewText(kind: "text", body: "**RDV** à _midi_", deleted: false), "RDV à midi")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "*la* plage", deleted: false), "📷 la plage")
        XCTAssertEqual(Queries.previewText(kind: "text", body: "snake_case", deleted: false), "snake_case")
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd ios/BijeKit && swift test --filter InlineMarkdownTests`
Expected: build error `cannot find 'InlineMarkdown' in scope`.

- [ ] **Step 3: Implement the parser**

`ios/BijeKit/Sources/BijeKit/Presentation/InlineMarkdown.swift`:

```swift
import Foundation

/// Bold and italic in message bodies: `**gras**`, `__italique__`, `*italique*`, `_italique_`.
/// Nothing else is interpreted (no links, code, headings or backslash escapes), so ordinary text
/// never loses a character: a delimiter that does not open AND close a span stays as typed.
/// A span opens on a delimiter not preceded by a letter or digit and followed by a non-space, and
/// closes on the same delimiter preceded by a non-space and not followed by a letter or digit, on the
/// same line (so `snake_case`, `2 * 3 * 4` and `a=*b*c` stay as typed). Spans nest.
public enum InlineMarkdown {
    public struct Span: Equatable, Sendable {
        public var text: String
        public var bold: Bool
        public var italic: Bool

        public init(_ text: String, bold: Bool = false, italic: Bool = false) {
            self.text = text
            self.bold = bold
            self.italic = italic
        }
    }

    public static func spans(_ source: String) -> [Span] {
        var out: [Span] = []
        parse(Array(source), bold: false, italic: false, into: &out)
        return out
    }

    /// The text without the markers (list previews, reply quotes, VoiceOver).
    public static func plainText(_ source: String) -> String {
        spans(source).map(\.text).joined()
    }

    /// For `Text(_:)`: SwiftUI draws `.stronglyEmphasized` bold and `.emphasized` italic.
    public static func attributed(_ source: String) -> AttributedString {
        var result = AttributedString()
        for span in spans(source) {
            var part = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.bold { intent.insert(.stronglyEmphasized) }
            if span.italic { intent.insert(.emphasized) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            result += part
        }
        return result
    }

    private enum Style { case bold, italic }

    private static func delimiter(_ chars: [Character], at index: Int) -> (marker: [Character], style: Style)? {
        let char = chars[index]
        guard char == "*" || char == "_" else { return nil }
        let doubled = index + 1 < chars.count && chars[index + 1] == char
        if char == "*" { return doubled ? (["*", "*"], .bold) : (["*"], .italic) }
        return doubled ? (["_", "_"], .italic) : (["_"], .italic)
    }

    private static func isWordChar(_ char: Character) -> Bool { char.isLetter || char.isNumber }

    private static func canOpen(_ chars: [Character], at index: Int, _ marker: [Character]) -> Bool {
        let after = index + marker.count
        guard after < chars.count, !chars[after].isWhitespace else { return false }
        if index > 0, isWordChar(chars[index - 1]) { return false }
        return true
    }

    /// Index of the closing marker for a span whose content starts at `start`, nil if none on this line.
    private static func closing(_ chars: [Character], from start: Int, _ marker: [Character]) -> Int? {
        var index = start + 1                              // at least one character inside
        while index + marker.count <= chars.count {
            if chars[index] == "\n" { return nil }
            if Array(chars[index..<(index + marker.count)]) == marker, !chars[index - 1].isWhitespace {
                let after = index + marker.count
                let next: Character? = after < chars.count ? chars[after] : nil
                let atWordEnd = next.map { !isWordChar($0) } ?? true
                // A single `*` or `_` must not be half of a double one (`*a**`).
                let whole = marker.count == 2 || (next != marker[0] && chars[index - 1] != marker[0])
                if atWordEnd && whole { return index }
            }
            index += 1
        }
        return nil
    }

    private static func parse(_ chars: [Character], bold: Bool, italic: Bool, into out: inout [Span]) {
        var buffer = ""
        var index = 0
        while index < chars.count {
            if let (marker, style) = delimiter(chars, at: index), canOpen(chars, at: index, marker),
               let close = closing(chars, from: index + marker.count, marker) {
                if !buffer.isEmpty {
                    out.append(Span(buffer, bold: bold, italic: italic))
                    buffer = ""
                }
                parse(Array(chars[(index + marker.count)..<close]),
                      bold: bold || style == .bold, italic: italic || style == .italic, into: &out)
                index = close + marker.count
                continue
            }
            buffer.append(chars[index])
            index += 1
        }
        if !buffer.isEmpty { out.append(Span(buffer, bold: bold, italic: italic)) }
    }
}
```

In `ios/BijeKit/Sources/BijeKit/Store/Queries.swift`, replace `previewText` with:

```swift
    /// Text of a message as a one-line preview, without bold/italic markers.
    public static func previewText(kind: String, body: String, deleted: Bool) -> String {
        if deleted { return "Message supprimé" }
        if kind == "system" { return body }
        let plain = InlineMarkdown.plainText(body)
        if kind == "image" { return plain.isEmpty ? "📷 Photo" : "📷 \(plain)" }
        return plain
    }
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd ios/BijeKit && swift test`
Expected: all tests pass (the existing `previewText` assertions in `QueriesTests` are unchanged by marker-free bodies).

- [ ] **Step 5: Render in the bubble**

In `ios/Bije/Design/MessageBubble.swift`, in `content`, replace

```swift
                Text(message.body).font(Theme.Typography.messageBody).fixedSize(horizontal: false, vertical: true)
```

with

```swift
                Text(InlineMarkdown.attributed(message.body))
                    .font(Theme.Typography.messageBody).fixedSize(horizontal: false, vertical: true)
```

(The edit draft keeps the raw `message.body`, so editing shows and keeps the markers.)

- [ ] **Step 6: Build and check**

Run the app build command (Global Constraints). Expected: `** BUILD SUCCEEDED **`. In the simulator against a local server, send `**gras** et _italique_ et snake_case` and `@ia réponds en **gras**`: the bubble shows bold and italic, `snake_case` intact, the list preview shows `gras et italique et snake_case`.

- [ ] **Step 7: Commit**

```bash
git add ios/BijeKit/Sources/BijeKit/Presentation/InlineMarkdown.swift ios/BijeKit/Tests/BijeKitTests/InlineMarkdownTests.swift ios/BijeKit/Sources/BijeKit/Store/Queries.swift ios/Bije/Design/MessageBubble.swift
git commit -m "feat(ios): bold and italic markers in message bubbles

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: iOS — jump-to-latest button with the count of new messages

Requires the context-menu fix (see Global Constraints).

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/JumpToLatest.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/JumpToLatestTests.swift`
- Modify: `ios/BijeKit/Tests/BijeKitTests/Support/Factories.swift` (`Make.row`)
- Modify: `ios/Bije/Design/MessageParts.swift` (`JumpToLatestButton`), `ios/Bije/Screens/ConversationView.swift`

**Interfaces:**
- Produces: `JumpToLatest` (`isVisible`, `newestLeftScreen(latestSeq:)`, `newestCameOnScreen()`, `newMessageCount(in:)`); test helper `Make.row(_ seq: Int64?, mine: Bool = false, kind: String = "text") -> MessageRow` (Tasks 6 and 9 use it); in `ConversationView`: `ScrollRequest`, `@State scrollRequest`, `rowView(_:_:)` (Tasks 5, 6, 9 edit `rowView` and use `scrollRequest`).

- [ ] **Step 1: Add the row factory**

In `ios/BijeKit/Tests/BijeKitTests/Support/Factories.swift`, add inside `enum Make`:

```swift
    /// A screen row; `seq: nil` is an unacknowledged send. Id "m<seq>" ("m0" when pending).
    static func row(_ seq: Int64?, mine: Bool = false, kind: String = "text") -> MessageRow {
        var record = MessageRecord(message("m\(seq ?? 0)", in: "g", seq: seq ?? 0, author: mine ? me : "tom"))
        record.seq = seq
        record.kind = kind
        if seq == nil { record.status = .pending }
        return MessageRow(message: record, author: nil, isMine: mine, reply: nil, reactions: [], receipt: nil,
                          pendingImage: nil)
    }
```

- [ ] **Step 2: Write the failing test**

`ios/BijeKit/Tests/BijeKitTests/JumpToLatestTests.swift`:

```swift
import XCTest
@testable import BijeKit

final class JumpToLatestTests: XCTestCase {
    func testHiddenWhileTheNewestMessageIsOnScreen() {
        let jump = JumpToLatest()
        XCTAssertFalse(jump.isVisible)
        XCTAssertEqual(jump.newMessageCount(in: [Make.row(3)]), 0)
    }

    func testCountsMessagesOfOthersArrivedSinceTheNewestLeftTheScreen() {
        var jump = JumpToLatest()
        jump.newestLeftScreen(latestSeq: 5)
        XCTAssertTrue(jump.isVisible)
        // Newest first: two from Tom, one of mine, one system line, then what was already there.
        let rows = [Make.row(9), Make.row(8), Make.row(7, mine: true), Make.row(6, kind: "system"),
                    Make.row(5), Make.row(4), Make.row(nil, mine: true)]
        XCTAssertEqual(jump.newMessageCount(in: rows), 2)
    }

    func testLeavingAgainKeepsTheFirstBaseline() {
        var jump = JumpToLatest()
        jump.newestLeftScreen(latestSeq: 5)
        jump.newestLeftScreen(latestSeq: 8)
        XCTAssertEqual(jump.newMessageCount(in: [Make.row(8), Make.row(7), Make.row(6)]), 3)
    }

    func testComingBackHidesAndResets() {
        var jump = JumpToLatest()
        jump.newestLeftScreen(latestSeq: 5)
        jump.newestCameOnScreen()
        XCTAssertFalse(jump.isVisible)
        XCTAssertEqual(jump.newMessageCount(in: [Make.row(6)]), 0)
    }

    func testNoAcknowledgedMessageYetCountsFromZero() {
        var jump = JumpToLatest()
        jump.newestLeftScreen(latestSeq: nil)
        XCTAssertEqual(jump.newMessageCount(in: [Make.row(1)]), 1)
    }
}
```

- [ ] **Step 3: Run it to verify it fails**

Run: `cd ios/BijeKit && swift test --filter JumpToLatestTests`
Expected: build error `cannot find 'JumpToLatest' in scope`.

- [ ] **Step 4: Implement**

`ios/BijeKit/Sources/BijeKit/Presentation/JumpToLatest.swift`:

```swift
import Foundation

/// The « ↓ » button of the conversation screen: visible while the newest message is off screen,
/// with the number of messages from others (system lines excluded) that arrived since it left.
public struct JumpToLatest: Equatable, Sendable {
    /// Highest acknowledged seq when the newest row left the screen; nil while it is on screen.
    private var baselineSeq: Int64?

    public init() {}

    public var isVisible: Bool { baselineSeq != nil }

    /// The newest row scrolled off screen. `latestSeq`: the highest acknowledged seq at that moment.
    public mutating func newestLeftScreen(latestSeq: Int64?) {
        guard baselineSeq == nil else { return }
        baselineSeq = latestSeq ?? 0
    }

    public mutating func newestCameOnScreen() {
        baselineSeq = nil
    }

    /// `rows` in any order (the screen passes its newest-first page).
    public func newMessageCount(in rows: [MessageRow]) -> Int {
        guard let baselineSeq else { return 0 }
        return rows.filter { !$0.isMine && $0.message.kind != "system" && ($0.message.seq ?? 0) > baselineSeq }.count
    }
}
```

- [ ] **Step 5: Run it to verify it passes**

Run: `cd ios/BijeKit && swift test --filter JumpToLatestTests`
Expected: 5 tests pass.

- [ ] **Step 6: Add the button view**

Append to `ios/Bije/Design/MessageParts.swift` (before the `#Preview`):

```swift
/// Round « ↓ » button over the message list, with the new-message count as a badge.
struct JumpToLatestButton: View {
    let newCount: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
                .background(.regularMaterial, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if newCount > 0 {
                        UnreadBadge(count: Int64(newCount)).offset(x: 6, y: -6)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(newCount > 0 ? "Aller aux derniers messages, \(newCount) nouveaux" : "Aller aux derniers messages")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("conversation.jumpToLatest")
    }
}
```

- [ ] **Step 7: Wire it in the conversation screen**

In `ios/Bije/Screens/ConversationView.swift`:

1. Add state next to `newestOnScreen`:

```swift
    /// The « ↓ » button: visible while the newest message is off screen.
    @State private var jump = JumpToLatest()
    /// A scroll the list performs once (`ScrollViewReader` lives inside `messageList`).
    @State private var scrollRequest: ScrollRequest?
```

2. Replace the whole `messageList` property (keep its doc comment) with:

```swift
    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(zip(rows, positions)), id: \.0.id) { row, position in
                        rowView(row, position)
                            .id(row.id)
                            .onAppear { rowAppeared(row) }
                            .onDisappear { if newestOnScreen == row.id { newestOnScreen = nil } }
                    }
                }
                .padding(.vertical, Theme.Spacing.s)
            }
            .scaleEffect(x: 1, y: -1)
            .scrollDismissesKeyboard(.interactively)
            .modifier(FlippedScrollFixes())
            .clipped()
            // Outside the flip: drawn upright at the visual bottom right.
            .overlay(alignment: .bottomTrailing) {
                if jump.isVisible {
                    JumpToLatestButton(newCount: jump.newMessageCount(in: rows)) { scrollToNewest() }
                        .padding(Theme.Spacing.m)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.default, value: jump.isVisible)
            .onChange(of: scrollRequest) { _, request in
                guard let request else { return }
                // In the flipped list the content's top is the visual bottom: `.top` shows the newest
                // message at the bottom edge; `.center` is the same either way.
                withAnimation { proxy.scrollTo(request.rowId, anchor: request.anchor) }
                scrollRequest = nil
            }
        }
    }

    /// One row of the flipped list. The row VStack is NOT flipped, so its first child is drawn lowest;
    /// each child is flipped back on its own, and the bubble's flip stays inside its context menu.
    @ViewBuilder private func rowView(_ row: MessageRow, _ position: BubblePosition) -> some View {
        VStack(spacing: 0) {
            bubble(row, position)
            if let label = position.daySeparator {
                DaySeparator(label: label).scaleEffect(x: 1, y: -1)
            }
        }
    }

    private func scrollToNewest() {
        guard let id = rows.first?.id else { return }
        scrollRequest = ScrollRequest(rowId: id, anchor: .top)
    }
```

3. In `body`, after the `.onChange(of: photoItem) { ... }` modifier, add:

```swift
        .onChange(of: newestOnScreen) { _, id in
            if id == nil {
                jump.newestLeftScreen(latestSeq: rows.lazy.compactMap(\.message.seq).first)
            } else {
                jump.newestCameOnScreen()
            }
        }
```

4. Next to the other private helper types at the bottom of the file (`MediaID`, `PageRequest`), add:

```swift
/// A one-shot programmatic scroll of the message list.
private struct ScrollRequest: Equatable {
    let rowId: String
    let anchor: UnitPoint
    /// Two identical requests in a row must both scroll.
    let nonce = UUID()
}
```

- [ ] **Step 8: Build and check**

Run the app build command. Expected: `** BUILD SUCCEEDED **`. Manual check (simulator, local server, two accounts): scroll up in a conversation → « ↓ » appears; have the other account send two messages → badge « 2 »; tap → the list scrolls to the newest message and the button disappears; the newest message is then marked read as before (the unread badge of the list clears). Long-press a bubble after scrolling: the row stays upright (context-menu fix preserved).

- [ ] **Step 9: Commit**

```bash
git add ios/BijeKit/Sources/BijeKit/Presentation/JumpToLatest.swift ios/BijeKit/Tests/BijeKitTests/JumpToLatestTests.swift ios/BijeKit/Tests/BijeKitTests/Support/Factories.swift ios/Bije/Design/MessageParts.swift ios/Bije/Screens/ConversationView.swift
git commit -m "feat(ios): jump-to-latest button with new message count

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: iOS — tap a quote to reach and highlight the original

Requires Task 4.

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Queries.swift` (`newestFirstIndex`)
- Test: `ios/BijeKit/Tests/BijeKitTests/QueriesTests.swift`
- Modify: `ios/Bije/Design/MessageBubble.swift` (`onTapReply`, `isHighlighted`), `ios/Bije/Screens/ConversationView.swift`

**Interfaces:**
- Consumes: `ScrollRequest`, `scrollRequest`, `limit`, `pageSize` of `ConversationView` (Task 4).
- Produces: `Queries.newestFirstIndex(_ db: Database, conversationId: String, messageId: String) throws -> Int?`; `MessageBubble(onTapReply: (() -> Void)?, isHighlighted: Bool)`.

- [ ] **Step 1: Write the failing test**

Add to `QueriesTests`:

```swift
    func testNewestFirstIndexLocatesCachedMessagesInPageOrder() throws {
        try store.applySnapshot(Make.snapshot(messages: (1...120).map { Make.message("m\($0)", in: "g", seq: Int64($0)) }),
                                cursor: 5)
        _ = try store.enqueueText(conversationId: "g", body: "en cours", replyToId: nil, authorId: Make.me)
        try store.reader.read { db in
            XCTAssertEqual(try Queries.newestFirstIndex(db, conversationId: "g", messageId: "m120"), 1,
                           "the pending send comes first")
            XCTAssertEqual(try Queries.newestFirstIndex(db, conversationId: "g", messageId: "m1"), 120)
            XCTAssertNil(try Queries.newestFirstIndex(db, conversationId: "g", messageId: "absent"))
            XCTAssertNil(try Queries.newestFirstIndex(db, conversationId: "other", messageId: "m1"),
                         "a message of another conversation")
        }
        let page = try page(limit: 150)
        XCTAssertEqual(page[120].message.id, "m1")
        XCTAssertEqual(page[1].message.id, "m120")
    }
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd ios/BijeKit && swift test --filter QueriesTests`
Expected: build error `type 'Queries' has no member 'newestFirstIndex'`.

- [ ] **Step 3: Implement**

In `Queries`, after `newestMessages`:

```swift
    /// Position of `messageId` in the newest-first order of `messagePage` (0 = newest), nil when the
    /// message is not in the local cache of that conversation (the server has no history route).
    public static func newestFirstIndex(_ db: Database, conversationId: String, messageId: String) throws -> Int? {
        guard let target = try MessageRecord.fetchOne(db, key: messageId), target.conversationId == conversationId else {
            return nil
        }
        guard let seq = target.seq else {
            return try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM messages WHERE conversationId = ? AND seq IS NULL AND localOrder > ?
                """, arguments: [conversationId, target.localOrder]) ?? 0
        }
        let pending = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM messages WHERE conversationId = ? AND seq IS NULL
            """, arguments: [conversationId]) ?? 0
        let newer = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM messages WHERE conversationId = ? AND seq > ?
            """, arguments: [conversationId, seq]) ?? 0
        return pending + newer
    }
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd ios/BijeKit && swift test --filter QueriesTests`
Expected: all `QueriesTests` pass.

- [ ] **Step 5: Make the quote tappable and the bubble highlightable**

In `ios/Bije/Design/MessageBubble.swift`:

1. Add properties after `onTapReaction`:

```swift
    /// Tap on the quoted message: bring the original on screen. nil in previews.
    var onTapReply: (() -> Void)?
    /// Brief highlight after a jump to this message.
    var isHighlighted = false
```

2. In `body`, after `.padding(.top, isPreview ? 0 : (position.startsRun ? Theme.Spacing.betweenRuns : Theme.Spacing.inRun))`, add:

```swift
        .background(isHighlighted ? Theme.Palette.primary.opacity(0.15) : Color.clear)
        .animation(.easeInOut(duration: 0.3), value: isHighlighted)
```

3. In `bubble`, replace

```swift
            if let reply = row.reply, !message.isDeleted {
                ReplyQuote(reply: reply, onOutgoing: row.isMine)
            }
```

with

```swift
            if let reply = row.reply, !message.isDeleted {
                if let onTapReply {
                    Button(action: onTapReply) { ReplyQuote(reply: reply, onOutgoing: row.isMine) }
                        .buttonStyle(.plain)
                } else {
                    ReplyQuote(reply: reply, onOutgoing: row.isMine)
                }
            }
```

4. In `.accessibilityActions { ... }` of `bubble`, add:

```swift
            if let onTapReply { Button("Voir le message cité", action: onTapReply) }
```

- [ ] **Step 6: Jump from the conversation screen**

In `ios/Bije/Screens/ConversationView.swift`:

1. Add state after `scrollRequest`:

```swift
    /// Server id of the quoted message to bring on screen once its page is loaded.
    @State private var jumpTarget: String?
    /// Row id flashing after a jump.
    @State private var highlightedId: String?
```

2. In `bubble(_:_:)`, pass the two new arguments to the first `MessageBubble(...)` (the list one, not the context-menu preview), after `onTapReaction: ...`:

```swift
            onTapReaction: { reaction in toggle(reaction.emoji, on: row, isMine: reaction.includesMe) },
            onTapReply: row.reply.map { reply in { jump(toMessage: reply.messageId) } },
            isHighlighted: highlightedId == row.id)
```

(i.e. replace the closing `onTapReaction: { ... })` with these three lines.)

3. In `body`, next to the `.onChange(of: newestOnScreen)` added in Task 4:

```swift
        .onChange(of: rows) { fulfillJump() }
```

4. Add in `// MARK: Actions`:

```swift
    /// Tap on a quote: load older pages from the cache until the original is in `rows`, scroll to it
    /// and flash it. A message older than the cache cannot be shown (no history route on the server).
    private func jump(toMessage messageId: String) {
        let id = conversationId
        let index = (try? live.store.reader.read { db in
            try Queries.newestFirstIndex(db, conversationId: id, messageId: messageId)
        }) ?? nil
        guard let index else {
            error = "Ce message est trop ancien pour être affiché."
            return
        }
        let needed = (index / Self.pageSize + 1) * Self.pageSize
        if needed > limit { limit = needed }
        jumpTarget = messageId
        fulfillJump()
    }

    private func fulfillJump() {
        guard let target = jumpTarget, let row = rows.first(where: { $0.message.id == target }) else { return }
        jumpTarget = nil
        scrollRequest = ScrollRequest(rowId: row.id, anchor: .center)
        highlightedId = row.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if highlightedId == row.id { highlightedId = nil }
        }
    }
```

- [ ] **Step 7: Build and check**

Run the app build command. Expected: `** BUILD SUCCEEDED **`. Manual check: in a conversation with more than 50 cached messages, reply to an old message, scroll to the bottom, tap the quote → older pages load, the original scrolls to the centre and flashes for about 1.5 s. A reply whose quote reads « Message plus ancien » shows the alert « Ce message est trop ancien pour être affiché. ».

- [ ] **Step 8: Commit**

```bash
git add ios/BijeKit/Sources/BijeKit/Store/Queries.swift ios/BijeKit/Tests/BijeKitTests/QueriesTests.swift ios/Bije/Design/MessageBubble.swift ios/Bije/Screens/ConversationView.swift
git commit -m "feat(ios): tapping a quote scrolls to and highlights the original

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: iOS — « non lus » separator at the first unread message

Requires Task 4 (`rowView`, `Make.row`).

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/UnreadDivider.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/UnreadDividerTests.swift`
- Modify: `ios/Bije/Design/MessageParts.swift` (`UnreadSeparator`), `ios/Bije/Screens/ConversationView.swift`

**Interfaces:**
- Produces: `UnreadDivider.placement(newestFirst: [MessageRow], lastReadSeq: Int64?) -> UnreadDivider.Placement?` (`rowId`, `count`, `label`); `rowView(_:_:divider:)` in `ConversationView` (Task 9 edits it).

- [ ] **Step 1: Write the failing test**

`ios/BijeKit/Tests/BijeKitTests/UnreadDividerTests.swift`:

```swift
import XCTest
@testable import BijeKit

final class UnreadDividerTests: XCTestCase {
    private func rows(_ seqs: ClosedRange<Int64>) -> [MessageRow] {
        seqs.reversed().map { Make.row($0) }
    }

    func testNothingBeforeTheReadPositionIsKnown() {
        XCTAssertNil(UnreadDivider.placement(newestFirst: rows(1...5), lastReadSeq: nil))
    }

    func testSitsAboveTheOldestUnreadMessage() {
        let placement = UnreadDivider.placement(newestFirst: rows(1...5), lastReadSeq: 3)
        XCTAssertEqual(placement?.rowId, "m4")
        XCTAssertEqual(placement?.count, 2)
        XCTAssertEqual(placement?.label, "2 messages non lus")
        XCTAssertEqual(UnreadDivider.placement(newestFirst: rows(1...5), lastReadSeq: 4)?.label, "1 message non lu")
    }

    func testNothingWhenEverythingIsRead() {
        XCTAssertNil(UnreadDivider.placement(newestFirst: rows(1...5), lastReadSeq: 5))
    }

    /// Review Focus 3.
    func testMyOwnMessagesAreNeverUnread() {
        let mineOnly = [Make.row(5, mine: true), Make.row(4, mine: true), Make.row(3)]
        XCTAssertNil(UnreadDivider.placement(newestFirst: mineOnly, lastReadSeq: 3))
        let interleaved = [Make.row(nil, mine: true), Make.row(6), Make.row(5, mine: true), Make.row(4), Make.row(3)]
        let placement = UnreadDivider.placement(newestFirst: interleaved, lastReadSeq: 3)
        XCTAssertEqual(placement?.rowId, "m4")
        XCTAssertEqual(placement?.count, 2)
    }

    /// Review Focus 3: with more unread than the loaded page, the bar would sit too high.
    func testNoSeparatorUntilEveryUnreadMessageIsLoaded() {
        XCTAssertNil(UnreadDivider.placement(newestFirst: rows(6...10), lastReadSeq: 2))
        XCTAssertEqual(UnreadDivider.placement(newestFirst: rows(3...10), lastReadSeq: 2)?.rowId, "m3")
        // My message right after the read position still proves the page reaches it.
        let page = [Make.row(5), Make.row(4, mine: true)]
        XCTAssertEqual(UnreadDivider.placement(newestFirst: page, lastReadSeq: 3)?.rowId, "m5")
    }
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd ios/BijeKit && swift test --filter UnreadDividerTests`
Expected: build error `cannot find 'UnreadDivider' in scope`.

- [ ] **Step 3: Implement**

`ios/BijeKit/Sources/BijeKit/Presentation/UnreadDivider.swift`:

```swift
import Foundation

/// The « n messages non lus » bar of the conversation screen (like WhatsApp): above the oldest
/// message from someone else with `seq > lastReadSeq`, where `lastReadSeq` is my read position when
/// the screen opened (the screen freezes it for the visit). Shown only when the loaded page reaches
/// `lastReadSeq + 1`, so the bar is never drawn above a partial set of unread messages.
public enum UnreadDivider {
    public struct Placement: Equatable, Sendable {
        /// `MessageRow.id` of the row the bar sits above.
        public var rowId: String
        public var count: Int

        public var label: String { count == 1 ? "1 message non lu" : "\(count) messages non lus" }
    }

    public static func placement(newestFirst rows: [MessageRow], lastReadSeq: Int64?) -> Placement? {
        guard let lastReadSeq else { return nil }
        let unread = rows.filter { !$0.isMine && ($0.message.seq ?? 0) > lastReadSeq }
        guard let oldest = unread.last,
              let oldestLoaded = rows.compactMap(\.message.seq).min(), oldestLoaded <= lastReadSeq + 1 else { return nil }
        return Placement(rowId: oldest.id, count: unread.count)
    }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd ios/BijeKit && swift test --filter UnreadDividerTests`
Expected: 6 tests pass.

- [ ] **Step 5: Add the separator view**

Append to `ios/Bije/Design/MessageParts.swift` (before the `#Preview`):

```swift
/// « 3 messages non lus » bar above the first unread message.
struct UnreadSeparator: View {
    let label: String

    var body: some View {
        Text(label)
            .font(Theme.Typography.daySeparator)
            .foregroundStyle(Theme.Palette.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.xs)
            .background(Theme.Palette.bubbleIncoming)
            .padding(.vertical, Theme.Spacing.s)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("conversation.unreadSeparator")
    }
}
```

- [ ] **Step 6: Wire it**

In `ios/Bije/Screens/ConversationView.swift`:

1. Add state after `highlightedId`:

```swift
    /// My read position when the screen opened, frozen for the visit (the « non lus » bar).
    @State private var lastReadAtOpen: Int64?
```

2. In the details observation (`for try await value in observation.values(in: live.store.reader)` of `Queries.conversationDetails`), right after `details = value`:

```swift
                    // The first value is read before anything is marked seen (marking needs a server
                    // round trip): it is the position the user left the conversation at.
                    if lastReadAtOpen == nil { lastReadAtOpen = value.me?.lastReadSeq }
```

3. In `messageList`, compute the placement once per render and pass it: replace

```swift
                LazyVStack(spacing: 0) {
                    ForEach(Array(zip(rows, positions)), id: \.0.id) { row, position in
                        rowView(row, position)
```

with

```swift
                let divider = UnreadDivider.placement(newestFirst: rows, lastReadSeq: lastReadAtOpen)
                LazyVStack(spacing: 0) {
                    ForEach(Array(zip(rows, positions)), id: \.0.id) { row, position in
                        rowView(row, position, divider: divider)
```

4. Replace `rowView` with:

```swift
    /// One row of the flipped list. The row VStack is NOT flipped, so its first child is drawn lowest
    /// (visual order top to bottom: day, « non lus », message); each child is flipped back on its own,
    /// and the bubble's flip stays inside its context menu.
    @ViewBuilder private func rowView(_ row: MessageRow, _ position: BubblePosition,
                                      divider: UnreadDivider.Placement?) -> some View {
        VStack(spacing: 0) {
            bubble(row, position)
            if let divider, divider.rowId == row.id {
                UnreadSeparator(label: divider.label).scaleEffect(x: 1, y: -1)
            }
            if let label = position.daySeparator {
                DaySeparator(label: label).scaleEffect(x: 1, y: -1)
            }
        }
    }
```

- [ ] **Step 7: Build and check**

Run the app build command. Expected: `** BUILD SUCCEEDED **`. Manual check: with account B send 3 messages while account A is on the list; open the conversation on A → « 3 messages non lus » sits above B's first message (below a day separator if the day changed); the bar stays during the visit, is gone on the next opening. Send 60 messages from B (more than a page): no bar until scrolling up loads the page that reaches the read position.

- [ ] **Step 8: Commit**

```bash
git add ios/BijeKit/Sources/BijeKit/Presentation/UnreadDivider.swift ios/BijeKit/Tests/BijeKitTests/UnreadDividerTests.swift ios/Bije/Design/MessageParts.swift ios/Bije/Screens/ConversationView.swift
git commit -m "feat(ios): unread separator at the first unread message

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: iOS — « + » in the reaction palette opens an emoji picker

Requires Task 1 on the server (longer emoji) and the context-menu fix.

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/EmojiInput.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/EmojiInputTests.swift`
- Create: `ios/Bije/Screens/EmojiPickerSheet.swift`
- Modify: `ios/Bije/Screens/ConversationView.swift` (`menu(for:)`, sheet)

**Interfaces:**
- Consumes: server limit of 16 scalars (Task 1).
- Produces: `EmojiInput.maxScalars`, `EmojiInput.lastEmoji(in: String) -> String?`, `EmojiInput.isEmoji(_: Character) -> Bool`; `EmojiPickerSheet(onPick: (String) -> Void)`.

- [ ] **Step 1: Write the failing test**

`ios/BijeKit/Tests/BijeKitTests/EmojiInputTests.swift`:

```swift
import XCTest
@testable import BijeKit

final class EmojiInputTests: XCTestCase {
    func testLastEmojiPicksTheLastGraphicEmoji() {
        XCTAssertEqual(EmojiInput.lastEmoji(in: "🙂"), "🙂")
        XCTAssertEqual(EmojiInput.lastEmoji(in: "ab🙂c"), "🙂")
        XCTAssertEqual(EmojiInput.lastEmoji(in: "🙂🎉"), "🎉")
        XCTAssertEqual(EmojiInput.lastEmoji(in: "\u{2764}\u{FE0F}"), "\u{2764}\u{FE0F}")              // ❤️
        XCTAssertEqual(EmojiInput.lastEmoji(in: "1\u{FE0F}\u{20E3}"), "1\u{FE0F}\u{20E3}")            // keycap
        XCTAssertEqual(EmojiInput.lastEmoji(in: "\u{1F1EB}\u{1F1F7}"), "\u{1F1EB}\u{1F1F7}")          // flag
        let kiss = "\u{1F469}\u{1F3FB}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F48B}\u{200D}\u{1F468}\u{1F3FC}"
        XCTAssertEqual(EmojiInput.lastEmoji(in: kiss), kiss)
    }

    func testTextWithoutEmojiGivesNothing() {
        for text in ["", "abc", "1", "#", "©", "  "] {
            XCTAssertNil(EmojiInput.lastEmoji(in: text), text)
        }
    }

    /// The server refuses more than 16 scalars (Task 1).
    func testSequencesLongerThanTheServerLimitAreRefused() {
        let tooLong = String(repeating: "\u{1F468}\u{200D}", count: 8) + "\u{1F468}"   // 17 scalars, one character
        XCTAssertEqual(tooLong.count, 1)
        XCTAssertGreaterThan(tooLong.unicodeScalars.count, EmojiInput.maxScalars)
        XCTAssertNil(EmojiInput.lastEmoji(in: tooLong))
    }
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd ios/BijeKit && swift test --filter EmojiInputTests`
Expected: build error `cannot find 'EmojiInput' in scope`.

- [ ] **Step 3: Implement**

`ios/BijeKit/Sources/BijeKit/Presentation/EmojiInput.swift`:

```swift
import Foundation

/// What the emoji picker accepts as a reaction: one emoji character (grapheme), at most
/// `maxScalars` Unicode scalars (the server limit).
public enum EmojiInput {
    public static let maxScalars = 16

    /// The last emoji typed in `text`, nil when it holds none.
    public static func lastEmoji(in text: String) -> String? {
        text.reversed().first { isEmoji($0) && $0.unicodeScalars.count <= maxScalars }.map(String.init)
    }

    /// Drawn as an emoji: an emoji-presentation scalar (🙂, flags), or an emoji scalar made graphic by
    /// what follows it (❤️ with VS16, keycaps, ZWJ sequences). Plain digits, `#` and `©` are not.
    public static func isEmoji(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first else { return false }
        if first.properties.isEmojiPresentation { return true }
        return first.properties.isEmoji && character.unicodeScalars.count > 1
    }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd ios/BijeKit && swift test --filter EmojiInputTests`
Expected: 3 tests pass.

- [ ] **Step 5: The picker sheet**

`ios/Bije/Screens/EmojiPickerSheet.swift`:

```swift
import BijeKit
import SwiftUI
import UIKit

/// « Réagir » sheet: a text field that opens on the emoji keyboard (when the user has it enabled;
/// otherwise the globe key switches to it). The first emoji typed is the reaction.
struct EmojiPickerSheet: View {
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.l) {
                Text("Choisis un emoji sur le clavier.")
                    .foregroundStyle(Theme.Palette.secondaryText)
                EmojiTextField(text: $text)
                    .frame(height: 64)
                Spacer()
            }
            .padding(Theme.Spacing.l)
            .navigationTitle("Réagir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .onChange(of: text) { _, value in
            guard !value.isEmpty else { return }
            if let emoji = EmojiInput.lastEmoji(in: value) {
                onPick(emoji)
                dismiss()
            } else {
                text = ""                                        // letters typed by mistake
            }
        }
    }
}

/// UITextField asking for the emoji keyboard: SwiftUI's TextField cannot choose the keyboard.
struct EmojiTextField: UIViewRepresentable {
    @Binding var text: String

    final class Field: UITextField {
        override var textInputMode: UITextInputMode? {
            UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
        }
    }

    final class Coordinator: NSObject {
        let text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        @objc func changed(_ field: UITextField) { text.wrappedValue = field.text ?? "" }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.textAlignment = .center
        field.font = .systemFont(ofSize: 44)
        field.tintColor = .clear
        field.accessibilityLabel = "Emoji"
        field.accessibilityIdentifier = "emojiPicker.field"
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        DispatchQueue.main.async { field.becomeFirstResponder() }
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        if field.text != text { field.text = text }
    }
}
```

- [ ] **Step 6: Wire the « + »**

In `ios/Bije/Screens/ConversationView.swift`:

1. Add state after `lastReadAtOpen`:

```swift
    /// Row whose « + » was tapped in the reaction palette.
    @State private var emojiPickerRow: MessageRow?
```

2. In `menu(for:)`, inside the `ControlGroup { ... }`, after the `ForEach(Self.quickReactions ...) { ... }`:

```swift
                Button { emojiPickerRow = row } label: { Label("Autre emoji", systemImage: "plus") }
```

3. In `body`, after the `.fullScreenCover(...) { PhotoViewer(...) }` modifier:

```swift
        .sheet(item: $emojiPickerRow) { row in
            EmojiPickerSheet { emoji in
                // A picker sets a reaction; it never removes one already there.
                let mine = row.reactions.first { $0.emoji == emoji }?.includesMe == true
                if !mine { toggle(emoji, on: row, isMine: false) }
            }
        }
```

- [ ] **Step 7: Build and check**

Run `cd ios && xcodegen generate` (new file), then the app build command. Expected: `** BUILD SUCCEEDED **`. Manual check: long-press a bubble → the palette shows the six quick emojis and « + »; « + » opens « Réagir » with the emoji keyboard; picking 🦄 adds a 🦄 capsule under the bubble; picking an emoji with skin tones works; typing a letter is ignored. On a server without Task 1, a 10-scalar emoji shows « Demande refusée par le serveur. ».

- [ ] **Step 8: Commit**

```bash
git add ios/BijeKit/Sources/BijeKit/Presentation/EmojiInput.swift ios/BijeKit/Tests/BijeKitTests/EmojiInputTests.swift ios/Bije/Screens/EmojiPickerSheet.swift ios/Bije/Screens/ConversationView.swift
git commit -m "feat(ios): any emoji as a reaction through a picker

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---
### Task 8: Server — « X a rejoint la conversation » system message

**Files:**
- Modify: `server/src/messages.rs` (`joined_body`, `insert_system_message`, read helpers, `delete`)
- Modify: `server/src/conversations.rs` (`add_member`, `add_member_route`)
- Modify: `server/src/ai/context.rs` (`format_line`, unit test)
- Test: `server/tests/conversations_test.rs` (two new tests, two updated assertions)
- Modify: `docs/superpowers/research/2026-09-30-server-api.md`

**Interfaces:**
- Produces: when `POST /conversations/{id}/members` adds someone, a `MessageDto` with `kind: "system"`, `author_id` = the new member, `body` = `"<display_name> a rejoint la conversation"`, delivered by `message.new` and inside the add-member `conversation.updated` bundle. Never pushed, never edited or deleted (400). Task 9 renders it.

- [ ] **Step 1: Write the failing tests**

Append to `server/tests/conversations_test.rs`:

```rust
async fn last_read(app: &TestApp, conv: Uuid, user: Uuid) -> i64 {
    sqlx::query_scalar("SELECT last_read_seq FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(user).fetch_one(&app.db).await.unwrap()
}

/// Review Focus 4.
#[tokio::test]
async fn adding_a_member_posts_a_discreet_system_message() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    app.send_text(&bob, conv, "salut").await;                                   // seq 1, unread for Alice
    app.auth_post(&bob, "/devices/push-token").json(&json!({ "apns_token": "tok-bob" })).send().await.unwrap();
    let c0 = app.cursor(&bob).await;

    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members"))
        .json(&json!({ "user_id": carol.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);

    let (kind, body, author, seq): (String, String, Uuid, i64) = sqlx::query_as(
        "SELECT kind, body, author_id, seq FROM messages WHERE conversation_id = $1 ORDER BY seq DESC LIMIT 1",
    )
    .bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!((kind.as_str(), body.as_str(), author, seq), ("system", "Carol a rejoint la conversation", carol.user_id, 2));

    let events = app.events_since(&bob, c0).await;
    let new = events.iter().find(|e| e["type"] == "message.new").expect("Bob receives the line");
    assert_eq!(new["payload"]["message"]["kind"], "system");

    assert_eq!(last_read(&app, conv, carol.user_id).await, 2, "the newcomer has nothing unread");
    assert_eq!(last_read(&app, conv, alice.user_id).await, 0, "Alice's older unread message stays unread");
    assert_eq!(last_read(&app, conv, bob.user_id).await, 1, "for Bob it is one more unread line");

    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty(), "a join never notifies");
}

#[tokio::test]
async fn system_messages_cannot_be_edited_or_deleted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Famille", &[]).await;
    app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": carol.user_id }))
        .send().await.unwrap();
    let id: Uuid = sqlx::query_scalar("SELECT id FROM messages WHERE conversation_id = $1 AND kind = 'system'")
        .bind(conv).fetch_one(&app.db).await.unwrap();

    let resp = app.auth_patch(&carol, &format!("/messages/{id}")).json(&json!({ "body": "x" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_delete(&carol, &format!("/messages/{id}")).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}
```

In the same file, update the two tests that now see the extra line:

- `member_added_to_existing_group_receives_the_conversation_in_incremental_sync`: replace
  `assert_eq!(p["conversation"]["last_seq"], 3);` with `assert_eq!(p["conversation"]["last_seq"], 4);` and
  `assert_eq!(bodies, ["un", "deux", "trois"]);` with
  `assert_eq!(bodies, ["un", "deux", "trois", "Carol a rejoint la conversation"]);`
- `new_member_starts_with_nothing_unread`: replace `assert_eq!(read, 3);` with
  `assert_eq!(read, 4, "the join line (seq 4) is read for the newcomer");`
  (the badge assertion `sent[0].badge == 1` after « quatre » is unchanged).

In `server/src/ai/context.rs`, add to `mod tests`:

```rust
    #[test]
    fn system_lines_have_no_author() {
        let mut join = msg(5, "Carol", "Carol a rejoint la conversation");
        join.kind = "system".into();
        assert_eq!(format_line(&join).unwrap(), "[2026-09-30 14:05] (Carol a rejoint la conversation)");
    }
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd server && cargo test --test conversations_test && cargo test system_lines_have_no_author`
Expected: `adding_a_member_posts_a_discreet_system_message` fails (the last message is Bob's text, not a system line), `system_messages_cannot_be_edited_or_deleted` panics in `fetch_one` (no row), the two updated tests fail on `3 != 4`, the context test fails (`Carol: Carol a rejoint…`).

- [ ] **Step 3: Implement the write path**

In `server/src/messages.rs`:

1. Add `use sqlx::PgConnection;` to the imports.
2. Replace `advance_read` with:

```rust
/// Moves the member's read position up to `seq` and emits `read.updated`, only when the stored value
/// really changed (the condition also makes it race-safe). With `only_if_caught_up`, only when the
/// member had read everything before `seq`: a line they caused is read, older unread stays unread.
async fn move_read(conn: &mut PgConnection, conversation_id: Uuid, user_id: Uuid, seq: i64, only_if_caught_up: bool) -> AppResult<bool> {
    let sql = if only_if_caught_up {
        "UPDATE members SET last_read_seq = $3 WHERE conversation_id = $1 AND user_id = $2 AND last_read_seq = $3 - 1"
    } else {
        "UPDATE members SET last_read_seq = $3 WHERE conversation_id = $1 AND user_id = $2 AND last_read_seq < $3"
    };
    let res = sqlx::query(sql).bind(conversation_id).bind(user_id).bind(seq).execute(&mut *conn).await?;
    if res.rows_affected() == 0 {
        return Ok(false);
    }
    events::emit(conn, Some(conversation_id), EventType::ReadUpdated,
        &json!({ "conversation_id": conversation_id, "user_id": user_id, "seq": seq })).await?;
    Ok(true)
}

/// Moves the member's read position up to `seq`. Returns whether it changed.
async fn advance_read(conn: &mut PgConnection, conversation_id: Uuid, user_id: Uuid, seq: i64) -> AppResult<bool> {
    move_read(conn, conversation_id, user_id, seq, false).await
}

/// Marks `seq` read only for a member who had read up to `seq - 1`.
pub(crate) async fn advance_read_if_caught_up(conn: &mut PgConnection, conversation_id: Uuid, user_id: Uuid, seq: i64) -> AppResult<bool> {
    move_read(conn, conversation_id, user_id, seq, true).await
}

/// Body of the line posted when someone joins a group (plain text: older apps draw it as a bubble).
pub fn joined_body(display_name: &str) -> String {
    format!("{display_name} a rejoint la conversation")
}

/// Appends a `system` message inside the caller's transaction (from `events::begin`): next seq,
/// insert, `message.new`. No push, no AI, no read change: callers decide.
pub async fn insert_system_message(conn: &mut PgConnection, conversation_id: Uuid, author_id: Uuid, body: &str) -> AppResult<MessageDto> {
    let seq: i64 = sqlx::query_scalar("UPDATE conversations SET last_seq = last_seq + 1 WHERE id = $1 RETURNING last_seq")
        .bind(conversation_id)
        .fetch_one(&mut *conn)
        .await?;
    let message = sqlx::query_as::<_, MessageDto>(&format!(
        "INSERT INTO messages (id, conversation_id, seq, author_id, kind, body)
         VALUES ($1, $2, $3, $4, 'system', $5)
         RETURNING {MESSAGE_COLUMNS}"
    ))
    .bind(Uuid::new_v4())
    .bind(conversation_id)
    .bind(seq)
    .bind(author_id)
    .bind(body)
    .fetch_one(&mut *conn)
    .await?;
    events::emit(conn, Some(conversation_id), EventType::MessageNew, &json!({ "message": message })).await?;
    Ok(message)
}
```

3. In `delete`, right after `authz::require_member(&state.db, current.conversation_id, auth.user_id).await?;`:

```rust
    if current.kind == "system" {
        return Err(AppError::bad_request("system messages cannot be deleted"));
    }
```

(`edit` already refuses every kind other than `text` and `image`.)

In `server/src/conversations.rs`:

1. Make `add_member` return the added user:

```rust
/// Inserts the member row and emits `member.added`. Returns the user when added, None when already a member.
async fn add_member(conn: &mut PgConnection, conversation_id: Uuid, user_id: Uuid, role: &str) -> AppResult<Option<UserDto>> {
```

and at its end replace `Ok(true)` with `Ok(Some(user))` and `None => Ok(false),` with `None => Ok(None),`. The callers in `create_direct` and `create_group` ignore the value and need no change.

2. Replace `add_member_route` with:

```rust
pub async fn add_member_route(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<AddMemberReq>) -> AppResult<StatusCode> {
    authz::require_group_admin(&state.db, id, auth.user_id, "direct conversations have fixed members").await?;
    let mut tx = events::begin(&state.db).await?;
    let added = add_member(&mut tx, id, req.user_id, "member").await?;
    if let Some(user) = &added {
        // A discreet line for everyone, never pushed. It counts as unread like any message
        // (last_seq - last_read_seq), except for the newcomer and the admin who added them when
        // they had read everything before it.
        let line = crate::messages::insert_system_message(&mut tx, id, user.id, &crate::messages::joined_body(&user.display_name)).await?;
        crate::messages::advance_read_if_caught_up(&mut tx, id, user.id, line.seq).await?;
        crate::messages::advance_read_if_caught_up(&mut tx, id, auth.user_id, line.seq).await?;
        // The new member's cursor predates the join: hand them the conversation itself
        // (same shape as the since=0 snapshot), which their incremental sync would not otherwise contain.
        let data = crate::sync::conversations_data(&mut tx, &[id]).await?;
        let conversation = data.conversations.into_iter().next().ok_or_else(|| AppError::not_found("conversation not found"))?;
        events::emit(
            &mut tx,
            Some(id),
            EventType::ConversationUpdated,
            &json!({ "conversation": conversation, "members": data.members, "messages": data.messages, "reactions": data.reactions }),
        )
        .await?;
    }
    tx.commit().await?;
    if added.is_some() {
        events::poke_conversation(&state, id).await;
    }
    Ok(StatusCode::NO_CONTENT)
}
```

In `server/src/ai/context.rs`, in `format_line`, add a first arm to the `match m.kind.as_str()`:

```rust
        "system" => return Some(format!("[{when}] ({})", truncate(&m.body, MAX_LINE_CHARS))),
```

and change its doc comment to: ``/// `[2026-09-30 14:05] Alice: texte`, or `[…] (Carol a rejoint la conversation)` for system lines. Deleted messages are skipped.``

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: all green.

- [ ] **Step 5: Update the contract**

In `docs/superpowers/research/2026-09-30-server-api.md`:

- `POST /conversations/{id}/members`, replace the « Events: » sentence with:

```markdown
When the user was added, a `system` message is posted (author = the new member, body `"<display_name> a rejoint la conversation"`). It is never pushed and counts as unread for the other members; it is marked read for the new member and for the admin who added them only if they had read everything before it (`read.updated`). Events: `member.added`, `message.new` (the system line), `read.updated` (0 to 2), then a `conversation.updated` with the full bundle (see section 5), which contains the system line.
```

- In section 3, after the MessageDto line, add: ``- `kind: "system"` messages are server-generated lines (joins). Clients draw them centred, without author, reply or reactions; `PATCH` and `DELETE` on them answer 400 `bad_request`.``

- [ ] **Step 6: Commit**

```bash
git add server/src/messages.rs server/src/conversations.rs server/src/ai/context.rs server/tests/conversations_test.rs docs/superpowers/research/2026-09-30-server-api.md
git commit -m "feat(server): post a system line when a member joins a group

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 9: iOS — draw system lines centred and discreet

Requires Task 4 (`Make.row`), Task 6 (`rowView(_:_:divider:)`) and the context-menu fix. Works on any server (an old server never sends `system`).

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Presentation/ReplyRule.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Queries.swift` (`conversationList` preview)
- Test: `ios/BijeKit/Tests/BijeKitTests/ConversationRulesTests.swift`, `ios/BijeKit/Tests/BijeKitTests/QueriesTests.swift`
- Modify: `ios/Bije/Design/MessageParts.swift` (`SystemMessageRow`), `ios/Bije/Screens/ConversationView.swift` (`rowView`)

**Interfaces:**
- Consumes: `MessageRecord.kind == "system"` (Task 8).
- Produces: `MessageRow.acceptsReplies == false` for system lines; list previews of system lines have no « Toi : » / « Léa : » prefix.

- [ ] **Step 1: Write the failing tests**

In `ConversationRulesTests.swift`, add to `ReplyRuleTests`:

```swift
    func testSystemLinesAcceptNoReply() {
        XCTAssertFalse(Make.row(4, kind: "system").acceptsReplies)
        XCTAssertTrue(Make.row(4).acceptsReplies)
    }
```

In `QueriesTests`:

```swift
    func testSystemLineInTheListHasNoAuthorPrefix() throws {
        var line = Make.message("s1", in: "g", seq: 2, author: Make.me, body: "Moi a rejoint la conversation")
        line.kind = "system"
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1), line]), cursor: 5)
        let item = try XCTUnwrap(try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }.first)
        let preview = try XCTUnwrap(item.lastMessage)
        XCTAssertFalse(preview.isMine)
        XCTAssertNil(preview.authorName)
        XCTAssertEqual(MessageText.listPreview(preview, isGroup: true), "Moi a rejoint la conversation")
    }
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd ios/BijeKit && swift test --filter "ReplyRuleTests|QueriesTests"`
Expected: `testSystemLinesAcceptNoReply` fails (`XCTAssertFalse failed`); `testSystemLineInTheListHasNoAuthorPrefix` fails (`isMine` is true, preview « Toi : … »).

- [ ] **Step 3: Implement**

In `ios/BijeKit/Sources/BijeKit/Presentation/ReplyRule.swift`, replace the property with:

```swift
    /// Replies point at a server message: only acknowledged rows (a seq, not a `local:` id) that
    /// are neither deleted nor system lines. Pending and failed sends offer no « Répondre ».
    public var acceptsReplies: Bool {
        message.status == .sent && message.seq != nil && message.kind != "system"
            && !message.id.hasPrefix(MessageRecord.localId(clientId: "")) && !message.isDeleted
    }
```

In `Queries.conversationList`, replace

```swift
                preview = MessagePreview(text: previewText(kind: last.kind, body: last.body, deleted: last.isDeleted),
                                         isMine: last.authorId == me, authorName: author?.displayName,
                                         date: last.createdAt, status: last.status)
```

with

```swift
                // A system line ("Léa a rejoint la conversation") already names its subject.
                let isSystem = last.kind == "system"
                preview = MessagePreview(text: previewText(kind: last.kind, body: last.body, deleted: last.isDeleted),
                                         isMine: !isSystem && last.authorId == me,
                                         authorName: isSystem ? nil : author?.displayName,
                                         date: last.createdAt, status: last.status)
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd ios/BijeKit && swift test`
Expected: all tests pass.

- [ ] **Step 5: The row view**

Append to `ios/Bije/Design/MessageParts.swift` (before the `#Preview`):

```swift
/// Server line such as « Léa a rejoint la conversation »: centred, small, no bubble, no menu.
struct SystemMessageRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Typography.daySeparator)
            .foregroundStyle(Theme.Palette.secondaryText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, Theme.Spacing.s)
            .accessibilityIdentifier("conversation.system")
    }
}
```

In `ios/Bije/Screens/ConversationView.swift`, in `rowView(_:_:divider:)`, replace the line `bubble(row, position)` with:

```swift
            if row.message.kind == "system" {
                // No context menu on this view: the flip goes directly on it.
                SystemMessageRow(text: row.message.body).scaleEffect(x: 1, y: -1)
            } else {
                bubble(row, position)
            }
```

- [ ] **Step 6: Build and check**

Run the app build command. Expected: `** BUILD SUCCEEDED **`. Manual check against a server with Task 8: an admin adds a member → every member sees « X a rejoint la conversation » centred in grey, with no long-press menu and no swipe-to-reply; the conversation list shows the line without prefix; bubbles before and after it are not grouped across it (`MessageLayout` already breaks runs on system items).

- [ ] **Step 7: Commit**

```bash
git add ios/BijeKit/Sources/BijeKit/Presentation/ReplyRule.swift ios/BijeKit/Sources/BijeKit/Store/Queries.swift ios/BijeKit/Tests/BijeKitTests/ConversationRulesTests.swift ios/BijeKit/Tests/BijeKitTests/QueriesTests.swift ios/Bije/Design/MessageParts.swift ios/Bije/Screens/ConversationView.swift
git commit -m "feat(ios): render system lines centred and discreet

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 10: Server — personal conversation folders

**Files:**
- Create: `server/migrations/0002_folders.sql`
- Create: `server/src/folders.rs`
- Modify: `server/src/lib.rs`, `server/src/app.rs` (routes), `server/src/events.rs` (`FoldersChanged`, `emit_private`), `server/src/sync.rs` (event filter)
- Test: `server/tests/folders_test.rs`
- Modify: `docs/superpowers/research/2026-09-30-server-api.md`

**Interfaces:**
- Produces (Task 11 consumes):
  - `GET /folders` → 200 `{"folders":[{"id":uuid,"name":string,"created_at":ts}],"items":[{"conversation_id":uuid,"folder_id":uuid}]}` (folders sorted by `lower(name)`; items only for conversations I am still a member of).
  - `POST /folders {"name"}` → 201 FolderDto. `PATCH /folders/{id} {"name"}` → 200 FolderDto. `DELETE /folders/{id}` → 204 (its conversations go back to « no folder »).
  - `PUT /conversations/{id}/folder {"folder_id": uuid|null}` → 204.
  - Names: trimmed, 1 to 40 characters, no control character, unique per user ignoring case (400 `bad_request`); at most 50 folders (400). Someone else's or an unknown folder: 404 `not_found`. Not a member of the conversation: 403 `not_member`.
  - Every change emits `folders.changed` with payload `{}` and `conversation_id: null`, delivered only to the folder owner (all their devices) through `events.user_id`, and pokes the owner.

- [ ] **Step 1: Write the failing tests**

`server/tests/folders_test.rs`:

```rust
mod common;

use common::{assert_error, Session, TestApp};
use serde_json::json;
use uuid::Uuid;

async fn folders(app: &TestApp, s: &Session) -> serde_json::Value {
    let resp = app.auth_get(s, "/folders").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

async fn create_folder(app: &TestApp, s: &Session, name: &str) -> String {
    let resp = app.auth_post(s, "/folders").json(&json!({ "name": name })).send().await.unwrap();
    assert_eq!(resp.status(), 201, "create folder {name}");
    let body: serde_json::Value = resp.json().await.unwrap();
    body["id"].as_str().unwrap().to_string()
}

#[tokio::test]
async fn folders_crud_and_conversation_assignment() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;

    let resp = app.auth_post(&alice, "/folders").json(&json!({ "name": "  Perso " })).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let folder: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(folder["name"], "Perso");
    assert!(folder["created_at"].is_string());
    let folder_id = folder["id"].as_str().unwrap().to_string();

    let resp = app.auth_put(&alice, &format!("/conversations/{conv}/folder")).json(&json!({ "folder_id": folder_id }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let body = folders(&app, &alice).await;
    assert_eq!(body["folders"].as_array().unwrap().len(), 1);
    assert_eq!(body["items"], json!([{ "conversation_id": conv, "folder_id": folder_id }]));

    let resp = app.auth_patch(&alice, &format!("/folders/{folder_id}")).json(&json!({ "name": "Famille proche" }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let renamed: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(renamed["name"], "Famille proche");

    let resp = app.auth_put(&alice, &format!("/conversations/{conv}/folder")).json(&json!({ "folder_id": null }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert!(folders(&app, &alice).await["items"].as_array().unwrap().is_empty());

    app.auth_put(&alice, &format!("/conversations/{conv}/folder")).json(&json!({ "folder_id": folder_id }))
        .send().await.unwrap();
    let resp = app.auth_delete(&alice, &format!("/folders/{folder_id}")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let body = folders(&app, &alice).await;
    assert!(body["folders"].as_array().unwrap().is_empty());
    assert!(body["items"].as_array().unwrap().is_empty(), "deleting a folder empties it");
}

#[tokio::test]
async fn folder_names_are_validated() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    for name in ["   ".to_string(), "x".repeat(41), "a\u{7}b".to_string()] {
        let resp = app.auth_post(&alice, "/folders").json(&json!({ "name": name })).send().await.unwrap();
        assert_error(resp, 400, "bad_request").await;
    }
    create_folder(&app, &alice, "Perso").await;
    let resp = app.auth_post(&alice, "/folders").json(&json!({ "name": "perso" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let other = create_folder(&app, &alice, "Travail").await;
    let resp = app.auth_patch(&alice, &format!("/folders/{other}")).json(&json!({ "name": "PERSO" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    // Bob may use the same name: uniqueness is per user.
    let bob = app.register("Bob").await;
    create_folder(&app, &bob, "Perso").await;
}

/// Review Focus 5.
#[tokio::test]
async fn folders_are_private() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let alice2 = app.second_device(&alice, "Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let alone = app.create_group(&alice, "Moi seule", &[]).await;
    let bob_c0 = app.cursor(&bob).await;
    let alice2_c0 = app.cursor(&alice2).await;

    let folder = create_folder(&app, &alice, "Perso").await;

    // Only Alice's devices hear about it, with an empty payload.
    let theirs = app.events_since(&bob, bob_c0).await;
    assert!(theirs.iter().all(|e| e["type"] != "folders.changed"), "{theirs:?}");
    let mine = app.events_since(&alice2, alice2_c0).await;
    let changed: Vec<_> = mine.iter().filter(|e| e["type"] == "folders.changed").collect();
    assert_eq!(changed.len(), 1);
    assert!(changed[0]["conversation_id"].is_null());
    assert_eq!(changed[0]["payload"], json!({}));

    // Bob can neither see, rename, delete nor fill Alice's folder.
    assert!(folders(&app, &bob).await["folders"].as_array().unwrap().is_empty());
    let resp = app.auth_patch(&bob, &format!("/folders/{folder}")).json(&json!({ "name": "X" })).send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
    let resp = app.auth_delete(&bob, &format!("/folders/{folder}")).send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
    let resp = app.auth_put(&bob, &format!("/conversations/{conv}/folder")).json(&json!({ "folder_id": folder }))
        .send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
    // A conversation Bob is not in cannot be filed; an unknown folder is not found.
    let resp = app.auth_put(&bob, &format!("/conversations/{alone}/folder")).json(&json!({ "folder_id": null }))
        .send().await.unwrap();
    assert_error(resp, 403, "not_member").await;
    let resp = app.auth_put(&alice, &format!("/conversations/{conv}/folder")).json(&json!({ "folder_id": Uuid::new_v4() }))
        .send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
}

#[tokio::test]
async fn leaving_a_conversation_hides_its_folder_item() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let folder = create_folder(&app, &bob, "Perso").await;
    app.auth_put(&bob, &format!("/conversations/{conv}/folder")).json(&json!({ "folder_id": folder }))
        .send().await.unwrap();
    app.auth_delete(&bob, &format!("/conversations/{conv}/members/{}", bob.user_id)).send().await.unwrap();
    assert!(folders(&app, &bob).await["items"].as_array().unwrap().is_empty());
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd server && cargo test --test folders_test`
Expected: every test fails on a 404 (no `/folders` route).

- [ ] **Step 3: Migration**

`server/migrations/0002_folders.sql`:

```sql
-- Personal conversation folders (backlog batch 1). Additive only: a rolled-back binary ignores all of it.

-- Events visible to one user only (all their devices). NULL = the existing rules (conversation
-- members, or everyone when conversation_id is NULL). A rolled-back binary ignores this column and
-- would show such events to everyone, so their payloads never carry private data.
ALTER TABLE events ADD COLUMN user_id UUID;
CREATE INDEX events_user_id_id_idx ON events (user_id, id) WHERE user_id IS NOT NULL;

CREATE TABLE folders (
    id UUID PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX folders_user_name_idx ON folders (user_id, lower(name));

-- One folder per (user, conversation); no row = « Sans dossier ».
CREATE TABLE folder_items (
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    conversation_id UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    folder_id UUID NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
    PRIMARY KEY (user_id, conversation_id)
);
CREATE INDEX folder_items_folder_id_idx ON folder_items (folder_id);
```

- [ ] **Step 4: Private events and the sync filter**

In `server/src/events.rs`:

1. Add the variant to `EventType` and its `as_str` arm:

```rust
    #[serde(rename = "folders.changed")]
    FoldersChanged,
```

```rust
            EventType::FoldersChanged => "folders.changed",
```

2. After `emit`, add:

```rust
/// Appends an event visible to `user_id` only (all their devices), inside an `events::begin`
/// transaction; `conversation_id` is NULL. The payload must hold nothing private: a rolled-back
/// binary ignores `events.user_id` and would deliver the event to everyone.
pub async fn emit_private(conn: &mut PgConnection, user_id: Uuid, kind: EventType, payload: &impl Serialize) -> AppResult<i64> {
    let payload = serde_json::to_value(payload).map_err(crate::error::AppError::internal)?;
    let id: i64 = sqlx::query_scalar("INSERT INTO events (conversation_id, user_id, type, payload) VALUES (NULL, $1, $2, $3) RETURNING id")
        .bind(user_id)
        .bind(kind.as_str())
        .bind(payload)
        .fetch_one(conn)
        .await?;
    Ok(id)
}
```

In `server/src/sync.rs`, replace the `WHERE` clause of the incremental query (inside the `format!`) with:

```rust
         WHERE e.id > $1 AND e.id <= $4 AND (
             (e.user_id IS NULL AND (
                 e.conversation_id IS NULL
                 OR e.conversation_id IN (SELECT conversation_id FROM members WHERE user_id = $2)
                 OR (e.type = 'member.removed' AND e.payload->>'user_id' = $2::text)
             ))
             OR e.user_id = $2
         )
```

- [ ] **Step 5: The routes**

`server/src/folders.rs`:

```rust
use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    authz,
    db::is_unique_violation,
    error::{AppError, AppResult},
    events::{self, EventType},
    state::AppState,
};

pub const MAX_FOLDER_NAME_CHARS: usize = 40;
pub const MAX_FOLDERS_PER_USER: i64 = 50;

#[derive(Debug, Clone, Serialize, sqlx::FromRow, PartialEq)]
pub struct FolderDto {
    pub id: Uuid,
    pub name: String,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
}

#[derive(Debug, Clone, Serialize, sqlx::FromRow, PartialEq)]
pub struct FolderItemDto {
    pub conversation_id: Uuid,
    pub folder_id: Uuid,
}

#[derive(Serialize)]
pub struct FoldersResp {
    pub folders: Vec<FolderDto>,
    pub items: Vec<FolderItemDto>,
}

#[derive(Deserialize)]
pub struct FolderNameReq {
    pub name: String,
}

#[derive(Deserialize)]
pub struct SetFolderReq {
    /// `null` or absent: the conversation leaves its folder.
    #[serde(default)]
    pub folder_id: Option<Uuid>,
}

pub fn validate_folder_name(name: &str) -> AppResult<String> {
    let name = name.trim();
    if name.is_empty() || name.chars().count() > MAX_FOLDER_NAME_CHARS || name.chars().any(char::is_control) {
        return Err(AppError::bad_request("folder name must be 1 to 40 characters"));
    }
    Ok(name.to_string())
}

fn name_taken() -> AppError {
    AppError::bad_request("folder name already used")
}

/// `folders.changed` for the owner only, with an empty payload (see `events::emit_private`):
/// clients refetch `GET /folders`.
async fn emit_changed(conn: &mut PgConnection, user_id: Uuid) -> AppResult<()> {
    events::emit_private(conn, user_id, EventType::FoldersChanged, &json!({})).await?;
    Ok(())
}

pub async fn list(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<FoldersResp>> {
    let folders = sqlx::query_as::<_, FolderDto>(
        "SELECT id, name, created_at FROM folders WHERE user_id = $1 ORDER BY lower(name), created_at",
    )
    .bind(auth.user_id)
    .fetch_all(&state.db)
    .await?;
    // Conversations left since they were filed are not listed.
    let items = sqlx::query_as::<_, FolderItemDto>(
        "SELECT fi.conversation_id, fi.folder_id FROM folder_items fi
         JOIN members m ON m.conversation_id = fi.conversation_id AND m.user_id = fi.user_id
         WHERE fi.user_id = $1 ORDER BY fi.conversation_id",
    )
    .bind(auth.user_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(FoldersResp { folders, items }))
}

pub async fn create(State(state): State<AppState>, auth: AuthUser, Json(req): Json<FolderNameReq>) -> AppResult<(StatusCode, Json<FolderDto>)> {
    let name = validate_folder_name(&req.name)?;
    let mut tx = events::begin(&state.db).await?;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM folders WHERE user_id = $1")
        .bind(auth.user_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= MAX_FOLDERS_PER_USER {
        return Err(AppError::bad_request("too many folders"));
    }
    let inserted = sqlx::query_as::<_, FolderDto>(
        "INSERT INTO folders (id, user_id, name) VALUES ($1, $2, $3) RETURNING id, name, created_at",
    )
    .bind(Uuid::new_v4())
    .bind(auth.user_id)
    .bind(&name)
    .fetch_one(&mut *tx)
    .await;
    let folder = match inserted {
        Ok(folder) => folder,
        Err(e) if is_unique_violation(&e) => return Err(name_taken()),
        Err(e) => return Err(e.into()),
    };
    emit_changed(&mut tx, auth.user_id).await?;
    tx.commit().await?;
    events::poke_users(&state, &[auth.user_id]);
    Ok((StatusCode::CREATED, Json(folder)))
}

pub async fn rename(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<FolderNameReq>) -> AppResult<Json<FolderDto>> {
    let name = validate_folder_name(&req.name)?;
    let mut tx = events::begin(&state.db).await?;
    let updated = sqlx::query_as::<_, FolderDto>(
        "UPDATE folders SET name = $3 WHERE id = $1 AND user_id = $2 RETURNING id, name, created_at",
    )
    .bind(id)
    .bind(auth.user_id)
    .bind(&name)
    .fetch_optional(&mut *tx)
    .await;
    let folder = match updated {
        Ok(Some(folder)) => folder,
        Ok(None) => return Err(AppError::not_found("folder not found")),
        Err(e) if is_unique_violation(&e) => return Err(name_taken()),
        Err(e) => return Err(e.into()),
    };
    emit_changed(&mut tx, auth.user_id).await?;
    tx.commit().await?;
    events::poke_users(&state, &[auth.user_id]);
    Ok(Json(folder))
}

pub async fn delete(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<StatusCode> {
    let mut tx = events::begin(&state.db).await?;
    // Its folder_items rows go with it (ON DELETE CASCADE): the conversations become « Sans dossier ».
    let res = sqlx::query("DELETE FROM folders WHERE id = $1 AND user_id = $2")
        .bind(id)
        .bind(auth.user_id)
        .execute(&mut *tx)
        .await?;
    if res.rows_affected() == 0 {
        return Err(AppError::not_found("folder not found"));
    }
    emit_changed(&mut tx, auth.user_id).await?;
    tx.commit().await?;
    events::poke_users(&state, &[auth.user_id]);
    Ok(StatusCode::NO_CONTENT)
}

pub async fn set_conversation_folder(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(conversation_id): Path<Uuid>,
    Json(req): Json<SetFolderReq>,
) -> AppResult<StatusCode> {
    authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let mut tx = events::begin(&state.db).await?;
    match req.folder_id {
        Some(folder_id) => {
            // Row lock: a concurrent delete of the folder cannot slip between the check and the insert.
            let owned: Option<(Uuid,)> = sqlx::query_as("SELECT id FROM folders WHERE id = $1 AND user_id = $2 FOR UPDATE")
                .bind(folder_id)
                .bind(auth.user_id)
                .fetch_optional(&mut *tx)
                .await?;
            if owned.is_none() {
                return Err(AppError::not_found("folder not found"));
            }
            sqlx::query(
                "INSERT INTO folder_items (user_id, conversation_id, folder_id) VALUES ($1, $2, $3)
                 ON CONFLICT (user_id, conversation_id) DO UPDATE SET folder_id = EXCLUDED.folder_id",
            )
            .bind(auth.user_id)
            .bind(conversation_id)
            .bind(folder_id)
            .execute(&mut *tx)
            .await?;
        }
        None => {
            sqlx::query("DELETE FROM folder_items WHERE user_id = $1 AND conversation_id = $2")
                .bind(auth.user_id)
                .bind(conversation_id)
                .execute(&mut *tx)
                .await?;
        }
    }
    emit_changed(&mut tx, auth.user_id).await?;
    tx.commit().await?;
    events::poke_users(&state, &[auth.user_id]);
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn folder_name_validation() {
        assert_eq!(validate_folder_name("  Perso ").unwrap(), "Perso");
        assert!(validate_folder_name("   ").is_err());
        assert!(validate_folder_name(&"é".repeat(40)).is_ok());
        assert!(validate_folder_name(&"é".repeat(41)).is_err());
        assert!(validate_folder_name("a\nb").is_err());
    }
}
```

In `server/src/lib.rs`, add `pub mod folders;` after `pub mod events;`.

In `server/src/app.rs`, add `folders,` to the `use crate::{ ... }` list, and after `.route("/conversations/{id}/mute", ...)`:

```rust
        .route("/conversations/{id}/folder", put(folders::set_conversation_folder))
        .route("/folders", get(folders::list).post(folders::create))
        .route("/folders/{id}", patch(folders::rename).delete(folders::delete))
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: all green, the existing `sync_test` included (the filter keeps every public event).

- [ ] **Step 7: Update the contract**

In `docs/superpowers/research/2026-09-30-server-api.md`:

- In section 2, after `PUT /conversations/{id}/mute`, add:

```markdown
### Folders (personal)
Each user files conversations in their own folders; nobody else sees them.
- `GET /folders` → 200 `{"folders":[FolderDto],"items":[{"conversation_id":uuid,"folder_id":uuid}]}`. FolderDto: `{"id":uuid,"name":string,"created_at":ts}`, sorted by lower(name). Items only for conversations the caller is still a member of; a conversation without item is « Sans dossier ».
- `POST /folders` `{"name"}` → 201 FolderDto. `PATCH /folders/{id}` `{"name"}` → 200 FolderDto. `DELETE /folders/{id}` → 204 (its conversations lose their folder).
- `PUT /conversations/{id}/folder` `{"folder_id": uuid|null}` → 204 (`null`: no folder).
- Names trimmed, 1..=40 chars, no control chars, unique per user ignoring case; max 50 folders: 400 `bad_request`. Unknown or someone else's folder: 404 `not_found`. Not a member of the conversation: 403 `not_member`.
- Every change emits `folders.changed` (private, see section 5) and pokes the caller's devices.
```

- In section 5, add the table row `` | `folders.changed` | **null** | `{}`, delivered only to the folder owner (column `events.user_id`, not exposed); clients refetch `GET /folders` | ``, and end the « Recipients » sentence with: `` `conversation_id: null` = every user, except private events (`folders.changed`), which reach only their owner. ``

- [ ] **Step 8: Commit**

```bash
git add server/migrations/0002_folders.sql server/src/folders.rs server/src/lib.rs server/src/app.rs server/src/events.rs server/src/sync.rs server/tests/folders_test.rs docs/superpowers/research/2026-09-30-server-api.md
git commit -m "feat(server): personal conversation folders with private sync events

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 11: iOS — folders in BijeKit (wire, store, sync, actions)

Requires Task 10 on the server for the feature to show; safe against an older server (folders stay hidden).

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift`, `Models/Events.swift`, `Models/Requests.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Network/APIClient.swift`, `Network/HTTPAPIClient.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Schema.swift`, `Store/Records.swift`, `Store/Store.swift` (`wipeAll`), `Store/Store+Events.swift`
- Create: `ios/BijeKit/Sources/BijeKit/Store/Store+Folders.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Queries.swift` (`ConversationListItem.folderId`, `FolderSection`, folder queries)
- Modify: `ios/BijeKit/Sources/BijeKit/Sync/SyncEngine.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Actions.swift`, `Session/Validation.swift` (`FolderName`)
- Test: `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift`, new `ios/BijeKit/Tests/BijeKitTests/FoldersTests.swift`

**Interfaces:**
- Consumes: the Task 10 routes and `folders.changed`.
- Produces (Task 12 consumes): `FolderRecord` (`id`, `name`, `createdAt`; `Identifiable`), `FolderSection` (`folderId: String?`, `name`, `items: [ConversationListItem]`, `id`), `ConversationListItem.folderId: String?`, `Queries.folders(_:) -> [FolderRecord]`, `Queries.foldersSupported(_:) -> Bool`, `Queries.folderSections(items:folders:) -> [FolderSection]`, `FolderName.validated(_:) -> String?`, `FolderName.invalidMessage`, `Store.replaceFolders(_:generation:)`, and on `LiveSession`: `createFolder(name:) async throws -> String`, `renameFolder(id:name:) async throws`, `deleteFolder(id:) async throws`, `move(conversationId:toFolder:) async throws`.

- [ ] **Step 1: Write the failing tests**

In `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift`, add to the scripts:

```swift
    var foldersResults: [Result<FoldersResponse, Error>] = []
```

and the methods:

```swift
    func folders() async throws -> FoldersResponse {
        record("folders")
        let next: Result<FoldersResponse, Error> = lock.withLock {
            foldersResults.isEmpty ? .success(FoldersResponse(folders: [], items: [])) : foldersResults.removeFirst()
        }
        return try next.get()
    }

    func createFolder(name: String) async throws -> FolderDTO {
        record("createFolder:\(name)")
        try voidResult.get()
        return FolderDTO(id: "f-new", name: name, createdAt: Make.t0)
    }

    func renameFolder(id: String, name: String) async throws -> FolderDTO {
        record("renameFolder:\(id):\(name)")
        try voidResult.get()
        return FolderDTO(id: id, name: name, createdAt: Make.t0)
    }

    func deleteFolder(id: String) async throws { record("deleteFolder:\(id)"); try voidResult.get() }

    func setConversationFolder(conversationId: String, folderId: String?) async throws {
        record("setFolder:\(conversationId):\(folderId ?? "none")")
        try voidResult.get()
    }
```

`ios/BijeKit/Tests/BijeKitTests/FoldersTests.swift`:

```swift
import GRDB
import XCTest
@testable import BijeKit

final class FoldersTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    private var engine: SyncEngine!

    override func setUpWithError() throws {
        store = try Store.inMemory()
        api = FakeAPIClient()
        engine = SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
    }

    private let perso = FolderDTO(id: "f1", name: "Perso", createdAt: Make.t0)
    private let amis = FolderDTO(id: "f2", name: "amis", createdAt: Make.t0)

    /// Group "g" (older activity) and group "h" (newer activity).
    private func twoConversations() -> Snapshot {
        var snapshot = Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)])
        snapshot.conversations.append(Make.conversation("h", title: "Travail", lastSeq: 1))
        snapshot.members.append(Make.member("h", Make.me))
        snapshot.messages.append(Make.message("n1", in: "h", seq: 1, createdAt: Make.t0.addingTimeInterval(9999)))
        return snapshot
    }

    private func supported() throws -> Bool { try store.reader.read { db in try Queries.foldersSupported(db) } }
    private func folderNames() throws -> [String] { try store.reader.read { db in try Queries.folders(db).map(\.name) } }

    func testFirstSyncFetchesFoldersAndMarksThemSupported() async throws {
        api.syncResults = [.success(SyncResponse(snapshot: twoConversations(), cursor: 40))]
        api.foldersResults = [.success(FoldersResponse(folders: [perso, amis],
                                                       items: [FolderItemDTO(conversationId: "g", folderId: "f1")]))]
        try await engine.sync()
        XCTAssertTrue(try supported())
        XCTAssertEqual(try folderNames(), ["amis", "Perso"], "sorted ignoring case")
        let list = try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }
        XCTAssertEqual(list.first { $0.id == "g" }?.folderId, "f1")
        XCTAssertNil(list.first { $0.id == "h" }?.folderId)
    }

    func testFoldersAreRefetchedOnlyAfterAFoldersChangedEvent() async throws {
        api.syncResults = [.success(SyncResponse(snapshot: twoConversations(), cursor: 40))]
        try await engine.sync()
        api.syncResults = [.success(SyncResponse(cursor: 41))]
        try await engine.sync()
        XCTAssertEqual(api.calls.filter { $0 == "folders" }.count, 1, "nothing changed: no refetch")
        api.syncResults = [.success(SyncResponse(events: [Make.event(42, .foldersChanged, conversation: nil)], cursor: 42))]
        api.foldersResults = [.success(FoldersResponse(folders: [perso], items: []))]
        try await engine.sync()
        XCTAssertEqual(api.calls.filter { $0 == "folders" }.count, 2)
        XCTAssertEqual(try folderNames(), ["Perso"])
    }

    /// Review Focus 1: a server older than folders answers 404 to GET /folders.
    func testOldServerWithoutFoldersHidesThemAndSyncStillSucceeds() async throws {
        api.syncResults = [.success(SyncResponse(snapshot: twoConversations(), cursor: 40))]
        api.foldersResults = [.failure(APIError.http(status: 404, code: "not_found", message: ""))]
        try await engine.sync()
        XCTAssertFalse(try supported())
        XCTAssertEqual(try store.cursor(), 40)
    }

    func testATransientFolderFailureIsRetriedOnTheNextPass() async throws {
        api.syncResults = [.success(SyncResponse(snapshot: twoConversations(), cursor: 40))]
        api.foldersResults = [.failure(APIError.transport(.notConnectedToInternet)),
                              .success(FoldersResponse(folders: [perso], items: []))]
        try await engine.sync()
        XCTAssertFalse(try supported())
        api.syncResults = [.success(SyncResponse(cursor: 41))]
        try await engine.sync()
        XCTAssertTrue(try supported())
        XCTAssertEqual(try folderNames(), ["Perso"])
    }

    func testSectionsListFoldersThenUnfiledByRecency() throws {
        try store.applySnapshot(twoConversations(), cursor: 40)
        try store.replaceFolders(FoldersResponse(folders: [perso, amis],
                                                 items: [FolderItemDTO(conversationId: "g", folderId: "f1")]))
        let sections = try store.reader.read { db in
            Queries.folderSections(items: try Queries.conversationList(db, me: Make.me), folders: try Queries.folders(db))
        }
        XCTAssertEqual(sections.map(\.name), ["amis", "Perso", "Sans dossier"])
        XCTAssertEqual(sections.map { $0.items.map(\.id) }, [[], ["g"], ["h"]], "empty folders are listed too")
    }

    func testLogoutForgetsFolders() throws {
        try store.replaceFolders(FoldersResponse(folders: [perso], items: []))
        try store.wipeAll()
        XCTAssertEqual(try folderNames(), [])
        XCTAssertFalse(try supported())
    }

    func testFolderEventDecodes() throws {
        let json = #"{"id":9,"conversation_id":null,"type":"folders.changed","payload":{},"created_at":"2026-10-03T10:00:00Z"}"#
        let event = try BijeJSON.decoder().decode(EventDTO.self, from: Data(json.utf8))
        XCTAssertEqual(event.payload, .foldersChanged)
    }

    func testFolderNameRule() {
        XCTAssertEqual(FolderName.validated("  Perso "), "Perso")
        XCTAssertNil(FolderName.validated("   "))
        XCTAssertNil(FolderName.validated(String(repeating: "é", count: 41)))
        XCTAssertEqual(FolderName.validated(String(repeating: "é", count: 40))?.count, 40)
    }

    func testSetFolderSendsAnExplicitNull() async throws {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in .init(status: 204, body: Data()) }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        try await client.setConversationFolder(conversationId: "g", folderId: nil)
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/conversations/g/folder")
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), #"{"folder_id":null}"#)
    }

    func testMovingAConversationCallsTheServerThenSyncs() async throws {
        try store.applySnapshot(twoConversations(), cursor: 40)
        let live = LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                               tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(),
                               connectivity: ConnectivityMonitor(), networkUpdates: AsyncStream { _ in })
        try await live.move(conversationId: "g", toFolder: "f1")
        XCTAssertEqual(api.calls.first, "setFolder:g:f1")
        XCTAssertTrue(api.calls.contains("sync:40"))
        live.stop()
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd ios/BijeKit && swift test --filter FoldersTests`
Expected: build errors (`cannot find type 'FoldersResponse' in scope`, `FolderDTO`, …).

- [ ] **Step 3: Wire types**

In `Models/DTOs.swift`, append:

```swift
public struct FolderDTO: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var createdAt: Date

    public init(id: String, name: String, createdAt: Date) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

public struct FolderItemDTO: Codable, Equatable, Sendable {
    public var conversationId: String
    public var folderId: String

    public init(conversationId: String, folderId: String) {
        self.conversationId = conversationId
        self.folderId = folderId
    }
}

/// `GET /folders`: my folders and which conversation is in which (none = « Sans dossier »).
public struct FoldersResponse: Codable, Equatable, Sendable {
    public var folders: [FolderDTO]
    public var items: [FolderItemDTO]

    public init(folders: [FolderDTO], items: [FolderItemDTO]) {
        self.folders = folders
        self.items = items
    }
}
```

In `Models/Events.swift`: in `init(from:)`, before `default:`, add

```swift
        case "folders.changed":
            payload = .foldersChanged
```

add `case foldersChanged` to `EventPayload` (after `case userUpdated(UserDTO)`), and the arm `case .foldersChanged: "folders.changed"` to `typeName` (before `.unknown`).

In `Models/Requests.swift`, append:

```swift
public struct FolderNameRequest: Encodable, Equatable, Sendable {
    public var name: String
}

/// `PUT /conversations/:id/folder`: `folder_id: null` is sent explicitly to leave the folder.
public struct SetFolderRequest: Encodable, Equatable, Sendable {
    public var folderId: String?

    enum CodingKeys: String, CodingKey { case folderId }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let folderId { try c.encode(folderId, forKey: .folderId) } else { try c.encodeNil(forKey: .folderId) }
    }
}
```

In `Network/APIClient.swift`, add to the protocol:

```swift
    func folders() async throws -> FoldersResponse
    func createFolder(name: String) async throws -> FolderDTO
    func renameFolder(id: String, name: String) async throws -> FolderDTO
    func deleteFolder(id: String) async throws
    func setConversationFolder(conversationId: String, folderId: String?) async throws
```

In `Network/HTTPAPIClient.swift`, after `summary(conversationId:)`:

```swift
    public func folders() async throws -> FoldersResponse {
        try await send("GET", "/folders")
    }

    public func createFolder(name: String) async throws -> FolderDTO {
        try await send("POST", "/folders", body: FolderNameRequest(name: name))
    }

    public func renameFolder(id: String, name: String) async throws -> FolderDTO {
        try await send("PATCH", "/folders/\(id)", body: FolderNameRequest(name: name))
    }

    public func deleteFolder(id: String) async throws {
        try await sendNoContent("DELETE", "/folders/\(id)")
    }

    public func setConversationFolder(conversationId: String, folderId: String?) async throws {
        try await sendNoContent("PUT", "/conversations/\(conversationId)/folder", body: SetFolderRequest(folderId: folderId))
    }
```

- [ ] **Step 4: Store**

In `Store/Schema.swift`, after the `"v1"` migration (before `return migrator`):

```swift
        migrator.registerMigration("v2-folders") { db in
            try db.create(table: "folders") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            // One row per filed conversation; none = « Sans dossier ».
            try db.create(table: "folderItems") { t in
                t.primaryKey("conversationId", .text)
                t.column("folderId", .text).notNull()
            }
        }
```

In `Store/Records.swift`, append:

```swift
public struct FolderRecord: Codable, Equatable, Sendable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "folders"
    public var id: String
    public var name: String
    public var createdAt: Date

    public init(_ dto: FolderDTO) {
        id = dto.id
        name = dto.name
        createdAt = dto.createdAt
    }
}

public struct FolderItemRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "folderItems"
    public var conversationId: String
    public var folderId: String

    public init(_ dto: FolderItemDTO) {
        conversationId = dto.conversationId
        folderId = dto.folderId
    }
}
```

and add `case foldersSupported` to `MetaKey`.

`Store/Store+Folders.swift`:

```swift
import Foundation
import GRDB

extension Store {
    /// `GET /folders` answer: replaces every folder and item, and records that the server has folders.
    /// Throws `StoreError.wiped` (and writes nothing) when `generation` is given and no longer current.
    public func replaceFolders(_ response: FoldersResponse, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try FolderItemRecord.deleteAll(db)
            try FolderRecord.deleteAll(db)
            for folder in response.folders { try FolderRecord(folder).save(db) }
            for item in response.items { try FolderItemRecord(item).save(db) }
            try Self.setMeta(db, .foldersSupported, "1")
        }
    }

    /// The server has no folder routes (an older release): forget folders and hide the feature.
    public func markFoldersUnsupported(generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try FolderItemRecord.deleteAll(db)
            try FolderRecord.deleteAll(db)
            try Self.setMeta(db, .foldersSupported, nil)
        }
    }
}
```

In `Store/Store.swift`, in `wipeAll()`, after `try OutboxRecord.deleteAll(db)`:

```swift
            try FolderItemRecord.deleteAll(db)
            try FolderRecord.deleteAll(db)
```

In `Store/Store+Events.swift`, in the first `switch event.payload`, before `case .unknown:`:

```swift
        case .foldersChanged:
            return                               // SyncEngine refetches GET /folders after the batch
```

- [ ] **Step 5: Queries**

In `Store/Queries.swift`:

1. Add to `ConversationListItem`, after `lastActivity`:

```swift
    /// My folder for this conversation, nil = « Sans dossier ».
    public var folderId: String? = nil
```

2. In `conversationList`, before `var items: [ConversationListItem] = []`:

```swift
        let folderOf = Dictionary(uniqueKeysWithValues: try FolderItemRecord.fetchAll(db).map { ($0.conversationId, $0.folderId) })
```

and add `folderId: folderOf[conversation.id]` as the last argument of `ConversationListItem(...)` (after `lastActivity: preview?.date ?? conversation.createdAt`).

3. After `ConversationDetails`, add:

```swift
/// One section of the « Dossiers » view of the conversation list.
public struct FolderSection: Identifiable, Equatable, Sendable {
    /// nil: the « Sans dossier » section.
    public var folderId: String?
    public var name: String
    /// Most recent first.
    public var items: [ConversationListItem]
    public var id: String { folderId.map { "folder:\($0)" } ?? "unfiled" }
}
```

4. Add to `enum Queries`:

```swift
    /// The server answered `GET /folders` (an older server has no folders: the app hides them).
    public static func foldersSupported(_ db: Database) throws -> Bool {
        try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                            arguments: [MetaKey.foldersSupported.rawValue]) == "1"
    }

    /// My folders by name, ignoring case and accents.
    public static func folders(_ db: Database) throws -> [FolderRecord] {
        try FolderRecord.fetchAll(db).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Folders in `folders` order (empty ones included), then « Sans dossier » when some conversation
    /// has no known folder. `items` keep their order (most recent first).
    public static func folderSections(items: [ConversationListItem], folders: [FolderRecord]) -> [FolderSection] {
        var sections = folders.map { folder in
            FolderSection(folderId: folder.id, name: folder.name, items: items.filter { $0.folderId == folder.id })
        }
        let known = Set(folders.map(\.id))
        let unfiled = items.filter { item in item.folderId.map { !known.contains($0) } ?? true }
        if !unfiled.isEmpty { sections.append(FolderSection(folderId: nil, name: "Sans dossier", items: unfiled)) }
        return sections
    }
```

- [ ] **Step 6: Sync**

In `Sync/SyncEngine.swift`:

1. Add a property after `onPassEnd`:

```swift
    /// `GET /folders` is due: at session start, after a snapshot, after a `folders.changed` event,
    /// and after a failed fetch. Folders never hold messages back: a failure only leaves them stale.
    private var foldersStale = true
```

2. In `loop()`, between `try await pullAll(generation: generation)` and `await outbox.flush()`:

```swift
            try await refreshFoldersIfStale(generation: generation)
```

3. In `pullAll`, right after the `do { response = try await api.sync(since: cursor) } catch … { … }` block:

```swift
            if response.snapshot != nil
                || response.events.contains(where: { $0.type == EventPayload.foldersChanged.typeName }) {
                foldersStale = true
            }
```

4. Add:

```swift
    private func refreshFoldersIfStale(generation: Int) async throws {
        guard foldersStale else { return }
        do {
            try store.replaceFolders(try await api.folders(), generation: generation)
            foldersStale = false
        } catch let error as APIError where error.status == 404 {
            // A server older than folders. The next session asks again (after a server upgrade).
            try store.markFoldersUnsupported(generation: generation)
            foldersStale = false
        } catch let error as APIError where error.isUnauthorized {
            throw error
        } catch let error as StoreError {
            throw error
        } catch {
            // Transport or server error: retried on the next pass.
        }
    }
```

- [ ] **Step 7: Actions and name rule**

In `Session/Validation.swift`, append:

```swift
/// Folder names, same rule as the server: trimmed, 1 to 40 characters.
public enum FolderName {
    public static let maxLength = 40
    public static let invalidMessage = "Le nom d'un dossier fait 1 à 40 caractères."

    public static func validated(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= maxLength else { return nil }
        return name
    }
}
```

In `Session/LiveSession+Actions.swift`, add before `// MARK: Profile and devices`:

```swift
    // MARK: Folders

    /// Returns the new folder's id. The `folders.changed` event pulled by the sync refreshes the store.
    @discardableResult
    public func createFolder(name: String) async throws -> String {
        let folder = try await api.createFolder(name: name)
        await syncNow()
        return folder.id
    }

    public func renameFolder(id: String, name: String) async throws {
        _ = try await api.renameFolder(id: id, name: name)
        await syncNow()
    }

    /// Its conversations go back to « Sans dossier ».
    public func deleteFolder(id: String) async throws {
        try await api.deleteFolder(id: id)
        await syncNow()
    }

    /// `folderId: nil` takes the conversation out of its folder.
    public func move(conversationId: String, toFolder folderId: String?) async throws {
        try await api.setConversationFolder(conversationId: conversationId, folderId: folderId)
        await syncNow()
    }
```

- [ ] **Step 8: Run the tests to verify they pass**

Run: `cd ios/BijeKit && swift test`
Expected: all tests pass, the existing `SyncEngineTests` and `SessionTests` included (the fake answers `GET /folders` with an empty list by default).

- [ ] **Step 9: Build the app**

Run the app build command. Expected: `** BUILD SUCCEEDED **` (nothing in the app uses folders yet).

- [ ] **Step 10: Commit**

```bash
git add ios/BijeKit/Sources ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift ios/BijeKit/Tests/BijeKitTests/FoldersTests.swift
git commit -m "feat(ios): sync personal folders into the local store

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 12: iOS — folders view of the conversation list

Requires Task 11.

**Files:**
- Modify: `ios/Bije/Screens/ConversationListView.swift`
- Create: `ios/Bije/Screens/FoldersView.swift`

**Interfaces:**
- Consumes: everything Task 11 produces.

- [ ] **Step 1: The folder manager**

`ios/Bije/Screens/FoldersView.swift`:

```swift
import BijeKit
import GRDB
import SwiftUI

/// « Dossiers » sheet: create (+), rename (tap), delete (swipe) my folders.
struct FoldersView: View {
    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var folders: [FolderRecord] = []
    @State private var creating = false
    @State private var renaming: FolderRecord?
    @State private var deleting: FolderRecord?
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(folders) { folder in
                    Button {
                        name = folder.name
                        renaming = folder
                    } label: {
                        Label(folder.name, systemImage: "folder").foregroundStyle(Color.primary)
                    }
                    .accessibilityHint("Renommer")
                    .swipeActions {
                        Button("Supprimer", role: .destructive) { deleting = folder }
                    }
                }
            }
            .overlay {
                if folders.isEmpty {
                    EmptyStateView(systemImage: "folder", title: "Aucun dossier", message: "Touche + pour en créer un.")
                }
            }
            .navigationTitle("Dossiers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        name = ""
                        creating = true
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Nouveau dossier")
                    .accessibilityIdentifier("folders.new")
                }
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
            .alert("Nouveau dossier", isPresented: $creating) {
                TextField("Nom", text: $name)
                Button("Annuler", role: .cancel) {}
                Button("Créer") { save { try await live.createFolder(name: $0) } }
            }
            .alert("Renommer le dossier", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Nom", text: $name)
                Button("Annuler", role: .cancel) {}
                Button("Renommer") {
                    guard let folder = renaming else { return }
                    save { try await live.renameFolder(id: folder.id, name: $0) }
                }
            }
            .confirmationDialog("Supprimer ce dossier ?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { folder in
                Button("Supprimer « \(folder.name) »", role: .destructive) {
                    run(reportingTo: $error) { try await live.deleteFolder(id: folder.id) }
                }
            } message: { _ in
                Text("Les conversations qu'il contient restent dans ta liste.")
            }
            .errorAlert($error)
            .task {
                let observation = ValueObservation.tracking { db in try Queries.folders(db) }
                do {
                    for try await value in observation.values(in: live.store.reader) { folders = value }
                } catch {}
            }
        }
    }

    private func save(_ action: @escaping @MainActor (String) async throws -> Void) {
        guard let valid = FolderName.validated(name) else {
            error = FolderName.invalidMessage
            return
        }
        run(reportingTo: $error) { try await action(valid) }
    }
}

#Preview("Dossiers") {
    FoldersView().environment(PreviewData.session())
}
```

- [ ] **Step 2: The list with its two modes**

In `ios/Bije/Screens/ConversationListView.swift`:

1. Replace the state block at the top of `ConversationListView` (from `@State private var items` to `@State private var error`) with:

```swift
    /// « Dossiers » (true) or « Récents » (false), remembered on this device.
    @AppStorage("conversationList.byFolder") private var byFolder = false
    @State private var list = ListContent()
    @State private var loaded = false
    @State private var path: [String] = []
    @State private var showNew = false
    @State private var showSettings = false
    @State private var showFolders = false
    /// Conversation waiting for « Nouveau dossier… » from its context menu.
    @State private var newFolderFor: String?
    @State private var newFolderName = ""
    @State private var error: String?

    private var items: [ConversationListItem] { list.items }
    private var showsFolders: Bool { byFolder && list.foldersSupported }
```

2. Replace the whole `List { ... }` content with:

```swift
            List {
                // The first row rather than a top inset: an inset hides the large title.
                if live.connectivity.isOffline {
                    OfflineBanner()
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                }
                if list.foldersSupported && !items.isEmpty {
                    Picker("Affichage", selection: $byFolder) {
                        Text("Récents").tag(false)
                        Text("Dossiers").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("list.mode")
                }
                if showsFolders {
                    ForEach(Queries.folderSections(items: items, folders: list.folders)) { section in
                        Section(section.name) {
                            if section.items.isEmpty {
                                Text("Aucune conversation")
                                    .font(Theme.Typography.listPreview)
                                    .foregroundStyle(Theme.Palette.secondaryText)
                            }
                            ForEach(section.items) { conversationRow($0) }
                        }
                    }
                } else {
                    ForEach(items) { conversationRow($0) }
                }
            }
```

3. In `.toolbar { ... }`, add after the two existing items:

```swift
                if showsFolders {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showFolders = true } label: {
                            Image(systemName: "folder.badge.gearshape").frame(minWidth: Theme.Size.minTapTarget,
                                                                              minHeight: Theme.Size.minTapTarget)
                        }
                        .accessibilityLabel("Gérer les dossiers")
                        .accessibilityIdentifier("list.folders")
                    }
                }
```

4. After `.sheet(isPresented: $showSettings) { SettingsView() }`, add:

```swift
            .sheet(isPresented: $showFolders) { FoldersView() }
            .alert("Nouveau dossier", isPresented: Binding(get: { newFolderFor != nil }, set: { if !$0 { newFolderFor = nil } })) {
                TextField("Nom", text: $newFolderName)
                Button("Annuler", role: .cancel) {}
                Button("Créer") { createFolderAndMove() }
            }
```

5. Replace the `.task { ... }` observation at the end of `body` with:

```swift
        .task {
            let me = live.me
            let observation = ValueObservation.tracking { db in
                ListContent(items: try Queries.conversationList(db, me: me), folders: try Queries.folders(db),
                            foldersSupported: try Queries.foldersSupported(db))
            }
            do {
                for try await value in observation.values(in: live.store.reader) {
                    list = value
                    loaded = true
                }
            } catch {}
        }
```

6. Add these members to `ConversationListView`, after `body`:

```swift
    @ViewBuilder private func conversationRow(_ item: ConversationListItem) -> some View {
        NavigationLink(value: item.id) { ConversationRow(item: item) }
            .listRowInsets(EdgeInsets(top: Theme.Spacing.s, leading: Theme.Spacing.l,
                                      bottom: Theme.Spacing.s, trailing: Theme.Spacing.l))
            .swipeActions {
                Button {
                    run(reportingTo: $error) {
                        try await live.mute(conversationId: item.id, until: item.isMuted ? nil : .distantFuture)
                    }
                } label: {
                    Label(item.isMuted ? "Réactiver" : "Sourdine",
                          systemImage: item.isMuted ? "bell" : "bell.slash")
                }
                .tint(Theme.Palette.primary)
            }
            .contextMenu {
                if list.foldersSupported {
                    Menu {
                        Button { move(item.id, to: nil) } label: {
                            Label("Sans dossier", systemImage: item.folderId == nil ? "checkmark" : "tray")
                        }
                        ForEach(list.folders) { folder in
                            Button { move(item.id, to: folder.id) } label: {
                                Label(folder.name, systemImage: item.folderId == folder.id ? "checkmark" : "folder")
                            }
                        }
                        Button {
                            newFolderName = ""
                            newFolderFor = item.id
                        } label: { Label("Nouveau dossier…", systemImage: "folder.badge.plus") }
                    } label: {
                        Label("Déplacer vers", systemImage: "folder")
                    }
                }
            }
    }

    private func move(_ conversationId: String, to folderId: String?) {
        run(reportingTo: $error) { try await live.move(conversationId: conversationId, toFolder: folderId) }
    }

    private func createFolderAndMove() {
        guard let conversationId = newFolderFor else { return }
        newFolderFor = nil
        guard let name = FolderName.validated(newFolderName) else {
            error = FolderName.invalidMessage
            return
        }
        run(reportingTo: $error) {
            let folderId = try await live.createFolder(name: name)
            try await live.move(conversationId: conversationId, toFolder: folderId)
        }
    }
```

7. Add at file scope, before `struct ConversationRow`:

```swift
/// What the list observes, in one read.
private struct ListContent: Equatable {
    var items: [ConversationListItem] = []
    var folders: [FolderRecord] = []
    var foldersSupported = false
}
```

(The empty-state `.overlay` keeps using `items`, now the computed property.)

- [ ] **Step 3: Build and check**

Run `cd ios && xcodegen generate`, then the app build command. Expected: `** BUILD SUCCEEDED **`. Manual check against a server with Task 10, two simulators logged in as the same user: the « Récents | Dossiers » control appears; in « Dossiers » the folder button opens « Dossiers »; create « Famille »; long-press a conversation → « Déplacer vers » → « Famille »: it moves under « Famille » on both devices within a second; rename then delete the folder: the conversation goes back to « Sans dossier ». Against a server without Task 10 the control never appears and the list looks as before.

- [ ] **Step 4: Commit**

```bash
git add ios/Bije/Screens/ConversationListView.swift ios/Bije/Screens/FoldersView.swift
git commit -m "feat(ios): folders view and folder management in the conversation list

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 13: Server — per-user message style

**Files:**
- Create: `server/migrations/0003_user_message_style.sql`
- Create: `server/src/style.rs`
- Modify: `server/src/lib.rs`, `server/src/dto.rs` (`UserDto`, `USER_COLUMNS`), `server/src/auth/routes.rs` (`UpdateMeReq`, `update_me`)
- Test: `server/tests/auth_test.rs` (new test)
- Modify: `docs/superpowers/research/2026-09-30-server-api.md`

**Interfaces:**
- Produces (Task 14 consumes): `UserDto` gains `"bubble_color": "#RRGGBB"|null, "text_color": "#RRGGBB"|null, "font": "default"|"rounded"|"serif"|"monospaced"|null` everywhere users appear (`/users`, snapshots, `member.added`, `user.updated`, `PATCH /users/me`). `PATCH /users/me` accepts `"message_style": {"bubble_color","text_color","font"}` (set; colours normalised to uppercase) or `null` (reset); absent = unchanged. Refused with 400 `bad_request`: malformed colour, unknown font, contrast below 4.5.

- [ ] **Step 1: Write the failing tests**

Append to `server/tests/auth_test.rs`:

```rust
#[tokio::test]
async fn message_style_is_validated_shared_and_resettable() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let c0 = app.cursor(&bob).await;

    let style = json!({ "bubble_color": "#ffd60a", "text_color": "#1C1C1E", "font": "rounded" });
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "message_style": style })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["bubble_color"], "#FFD60A");
    assert_eq!(body["text_color"], "#1C1C1E");
    assert_eq!(body["font"], "rounded");
    assert_eq!(body["display_name"], "Alice");

    // Everyone gets it: user.updated, and the snapshot users.
    let events = app.events_since(&bob, c0).await;
    let updated = events.iter().find(|e| e["type"] == "user.updated").expect("user.updated");
    assert_eq!(updated["payload"]["user"]["bubble_color"], "#FFD60A");
    let snapshot = app.sync_from(&bob, 0).await;
    let users = snapshot["snapshot"]["users"].as_array().unwrap();
    let alice_row = users.iter().find(|u| u["id"] == alice.user_id.to_string()).unwrap();
    assert_eq!(alice_row["font"], "rounded");

    // Unreadable, malformed or unknown values are refused and change nothing.
    for bad in [
        json!({ "bubble_color": "#777777", "text_color": "#FFFFFF", "font": "default" }),   // 4.48:1
        json!({ "bubble_color": "FFD60A", "text_color": "#1C1C1E", "font": "default" }),
        json!({ "bubble_color": "#FFD60A", "text_color": "#1C1C1E", "font": "comic" }),
    ] {
        let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "message_style": bad })).send().await.unwrap();
        assert_error(resp, 400, "bad_request").await;
    }
    let bubble: Option<String> = sqlx::query_scalar("SELECT bubble_color FROM users WHERE id = $1")
        .bind(alice.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(bubble.as_deref(), Some("#FFD60A"));

    // Absent leaves it, null resets it.
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "display_name": "Alicia" })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["bubble_color"], "#FFD60A");
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "message_style": null })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!(body["bubble_color"].is_null() && body["text_color"].is_null() && body["font"].is_null(), "{body}");
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd server && cargo test --test auth_test message_style_is_validated_shared_and_resettable`
Expected: FAIL at `assert_eq!(body["bubble_color"], "#FFD60A")` (`left: Null`): the field is unknown and ignored.

- [ ] **Step 3: Migration and DTO**

`server/migrations/0003_user_message_style.sql`:

```sql
-- Per-user message style (backlog batch 1). Additive: NULL = the default bubbles.
ALTER TABLE users ADD COLUMN bubble_color TEXT;   -- "#RRGGBB"
ALTER TABLE users ADD COLUMN text_color TEXT;     -- "#RRGGBB", contrast >= 4.5 with bubble_color
ALTER TABLE users ADD COLUMN font TEXT;           -- default | rounded | serif | monospaced
```

In `server/src/dto.rs`, add to `UserDto` after `kind`:

```rust
    /// Message style (`PATCH /users/me` `message_style`): all three set, or all three null.
    pub bubble_color: Option<String>,
    pub text_color: Option<String>,
    pub font: Option<String>,
```

and replace `USER_COLUMNS` with:

```rust
pub const USER_COLUMNS: &str = "id, display_name, avatar_media_id, kind, bubble_color, text_color, font";
```

- [ ] **Step 4: Validation**

`server/src/style.rs`:

```rust
use serde::Deserialize;

use crate::error::{AppError, AppResult};

pub const FONTS: [&str; 4] = ["default", "rounded", "serif", "monospaced"];
/// WCAG AA for normal text; the app checks the same threshold before saving.
pub const MIN_CONTRAST: f64 = 4.5;

#[derive(Debug, Deserialize)]
pub struct MessageStyleReq {
    pub bubble_color: String,
    pub text_color: String,
    pub font: String,
}

#[derive(Debug, PartialEq)]
pub struct MessageStyle {
    pub bubble_color: String,
    pub text_color: String,
    pub font: String,
}

/// "#1f4fff" or "#1F4FFF" → [0x1F, 0x4F, 0xFF].
pub fn parse_hex(s: &str) -> Option<[u8; 3]> {
    let digits = s.strip_prefix('#')?;
    if digits.len() != 6 || !digits.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    let v = u32::from_str_radix(digits, 16).ok()?;
    Some([(v >> 16) as u8, (v >> 8) as u8, v as u8])
}

pub fn relative_luminance(rgb: [u8; 3]) -> f64 {
    let lin = |c: u8| {
        let c = c as f64 / 255.0;
        if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
    };
    0.2126 * lin(rgb[0]) + 0.7152 * lin(rgb[1]) + 0.0722 * lin(rgb[2])
}

pub fn contrast_ratio(a: [u8; 3], b: [u8; 3]) -> f64 {
    let (la, lb) = (relative_luminance(a), relative_luminance(b));
    (la.max(lb) + 0.05) / (la.min(lb) + 0.05)
}

/// Checks a requested style and normalises the colours to "#RRGGBB" uppercase.
pub fn validate(req: &MessageStyleReq) -> AppResult<MessageStyle> {
    let bubble = parse_hex(&req.bubble_color).ok_or_else(|| AppError::bad_request("bubble_color must be #RRGGBB"))?;
    let text = parse_hex(&req.text_color).ok_or_else(|| AppError::bad_request("text_color must be #RRGGBB"))?;
    if !FONTS.contains(&req.font.as_str()) {
        return Err(AppError::bad_request("unknown font"));
    }
    if contrast_ratio(bubble, text) < MIN_CONTRAST {
        return Err(AppError::bad_request("text and bubble colors are not contrasted enough"));
    }
    Ok(MessageStyle {
        bubble_color: req.bubble_color.to_ascii_uppercase(),
        text_color: req.text_color.to_ascii_uppercase(),
        font: req.font.clone(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn req(bubble: &str, text: &str, font: &str) -> MessageStyleReq {
        MessageStyleReq { bubble_color: bubble.into(), text_color: text.into(), font: font.into() }
    }

    #[test]
    fn hex_parsing() {
        assert_eq!(parse_hex("#1f4fff"), Some([0x1F, 0x4F, 0xFF]));
        assert_eq!(parse_hex("1F4FFF"), None);
        assert_eq!(parse_hex("#1F4FF"), None);
        assert_eq!(parse_hex("#GGGGGG"), None);
        assert_eq!(parse_hex("#1F4FFF00"), None);
    }

    #[test]
    fn contrast_matches_wcag() {
        assert!((contrast_ratio([0, 0, 0], [255, 255, 255]) - 21.0).abs() < 1e-9);
        assert!(contrast_ratio([0x76, 0x76, 0x76], [255, 255, 255]) >= MIN_CONTRAST);   // 4.54
        assert!(contrast_ratio([0x77, 0x77, 0x77], [255, 255, 255]) < MIN_CONTRAST);    // 4.48
    }

    #[test]
    fn validation_normalises_and_refuses() {
        assert_eq!(
            validate(&req("#ffd60a", "#1c1c1e", "rounded")).unwrap(),
            MessageStyle { bubble_color: "#FFD60A".into(), text_color: "#1C1C1E".into(), font: "rounded".into() }
        );
        assert!(validate(&req("#777777", "#FFFFFF", "default")).is_err());
        assert!(validate(&req("#FFD60A", "#1C1C1E", "comic")).is_err());
        assert!(validate(&req("FFD60A", "#1C1C1E", "default")).is_err());
    }
}
```

In `server/src/lib.rs`, add `pub mod style;` after `pub mod state;`.

- [ ] **Step 5: The PATCH route**

In `server/src/auth/routes.rs`, add to `UpdateMeReq`:

```rust
    /// Absent: unchanged. `null`: back to the default bubbles. An object: set (validated).
    #[serde(default, deserialize_with = "double_option")]
    pub message_style: Option<Option<crate::style::MessageStyleReq>>,
```

In `update_me`, replace

```rust
    let name = req.display_name.as_deref().map(validate_display_name).transpose()?;
    if name.is_none() && req.avatar_media_id.is_none() {
```

with

```rust
    let name = req.display_name.as_deref().map(validate_display_name).transpose()?;
    let style = match &req.message_style {
        Some(Some(requested)) => Some(Some(crate::style::validate(requested)?)),
        Some(None) => Some(None),
        None => None,
    };
    if name.is_none() && req.avatar_media_id.is_none() && style.is_none() {
```

and, right before `let user = sqlx::query_as::<_, UserDto>(...)` at the end of `update_me`, add:

```rust
    if let Some(style) = &style {
        let (bubble, text, font) = match style {
            Some(s) => (Some(s.bubble_color.as_str()), Some(s.text_color.as_str()), Some(s.font.as_str())),
            None => (None, None, None),
        };
        sqlx::query("UPDATE users SET bubble_color = $2, text_color = $3, font = $4 WHERE id = $1")
            .bind(auth.user_id)
            .bind(bubble)
            .bind(text)
            .bind(font)
            .execute(&mut *tx)
            .await?;
    }
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: all green (existing user assertions only read the keys they know).

- [ ] **Step 7: Update the contract**

In `docs/superpowers/research/2026-09-30-server-api.md`:

- Section 3, replace the UserDto line with:

```markdown
- UserDto: `{"id":uuid,"display_name":string,"avatar_media_id":uuid|null,"kind":"human"|"bot","bubble_color":"#RRGGBB"|null,"text_color":"#RRGGBB"|null,"font":"default"|"rounded"|"serif"|"monospaced"|null}`. The three style fields are all set or all null (null = default bubbles); a server older than 2026-10 omits them.
```

- `PATCH /users/me`, replace the « Req » line with:

```markdown
Req (all optional): `{"display_name": string, "avatar_media_id": uuid|null, "message_style": {"bubble_color":"#RRGGBB","text_color":"#RRGGBB","font":"default"|"rounded"|"serif"|"monospaced"}|null}`. Absent = unchanged; `avatar_media_id: null` removes the avatar; uuid sets it (media must be owned by caller); `message_style: null` goes back to the default bubbles; an object sets the style (colours stored uppercase; refused with 400 if malformed, unknown font, or WCAG contrast between the two colours below 4.5).
```

- [ ] **Step 8: Commit**

```bash
git add server/migrations/0003_user_message_style.sql server/src/style.rs server/src/lib.rs server/src/dto.rs server/src/auth/routes.rs server/tests/auth_test.rs docs/superpowers/research/2026-09-30-server-api.md
git commit -m "feat(server): per-user message style with a contrast check

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 14: iOS — message style in BijeKit (wire, store, rule, action)

Requires Task 13 on the server for saving to succeed; reading works with any server.

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift` (`UserDTO`), `Store/Records.swift` (`UserRecord`), `Store/Schema.swift` (`"v3-message-style"`)
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/MessageStyle.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Models/Requests.swift` (`UpdateProfileRequest`, `MessageStyleChange`)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/Validation.swift` (`FeatureUnavailable`, `UserFacingError`)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Actions.swift` (`setMessageStyle`)
- Test: `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift`, new `ios/BijeKit/Tests/BijeKitTests/MessageStyleTests.swift`

**Interfaces:**
- Consumes: Task 13's `UserDto` fields and `message_style`.
- Produces (Task 15 consumes): `UserDTO`/`UserRecord` `.bubbleColor`, `.textColor`, `.font` (`String?`); `MessageStyle` (`bubble: RGB`, `text: RGB`, `typeface: MessageStyle.Typeface`, `init(bubble:text:typeface:)`, `init?(user: UserRecord)`, `contrast`, `isReadable`, `static presets`); `MessageStyle.Typeface` (`standard|rounded|serif|monospaced`, `rawValue` = server font key, `label`); `RGB.hex`; `MessageStyleChange`; `FeatureUnavailable.messageStyle`; `LiveSession.setMessageStyle(_: MessageStyle?) async throws`.

- [ ] **Step 1: Write the failing tests**

In `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift`, add to the scripts and recordings:

```swift
    var profileHandler: ((UpdateProfileRequest) -> UserDTO)?
    private(set) var profileRequests: [UpdateProfileRequest] = []
```

and replace `updateProfile(_:)` with:

```swift
    func updateProfile(_ request: UpdateProfileRequest) async throws -> UserDTO {
        record("updateProfile")
        lock.withLock { profileRequests.append(request) }
        return profileHandler?(request) ?? Make.user(Make.me, request.displayName ?? "Moi")
    }
```

`ios/BijeKit/Tests/BijeKitTests/MessageStyleTests.swift`:

```swift
import GRDB
import XCTest
@testable import BijeKit

final class MessageStyleTests: XCTestCase {
    private func user(bubble: String?, text: String?, font: String?) -> UserRecord {
        UserRecord(UserDTO(id: "lea", displayName: "Léa", bubbleColor: bubble, textColor: text, font: font))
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
        let new = #"{"id":"u1","display_name":"Léa","avatar_media_id":null,"kind":"human","bubble_color":"#FFD60A","text_color":"#1C1C1E","font":"rounded"}"#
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
                       #"{"message_style":{"bubble_color":"#1F4FFF","font":"rounded","text_color":"#FFFFFF"}}"#)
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
        let me = try XCTUnwrap(try store.reader.read { db in try Queries.user(db, id: Make.me) })
        XCTAssertEqual(MessageStyle(user: me), style)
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
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd ios/BijeKit && swift test --filter MessageStyleTests`
Expected: build errors (`extra arguments 'bubbleColor', 'textColor', 'font'`, `cannot find 'MessageStyle' in scope`).

- [ ] **Step 3: Wire and store**

In `Models/DTOs.swift`, in `UserDTO`, add after `kind`:

```swift
    /// Message style chosen by this user, all three nil for the default bubbles (and from servers
    /// older than the feature, which omit the keys).
    public var bubbleColor: String?
    public var textColor: String?
    public var font: String?
```

and replace its `init` with:

```swift
    public init(id: String, displayName: String, avatarMediaId: String? = nil, kind: String = "human",
                bubbleColor: String? = nil, textColor: String? = nil, font: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.avatarMediaId = avatarMediaId
        self.kind = kind
        self.bubbleColor = bubbleColor
        self.textColor = textColor
        self.font = font
    }
```

In `Store/Records.swift`, in `UserRecord`, add the same three properties after `kind`:

```swift
    public var bubbleColor: String?
    public var textColor: String?
    public var font: String?
```

and in `init(_ dto: UserDTO)`:

```swift
        bubbleColor = dto.bubbleColor
        textColor = dto.textColor
        font = dto.font
```

In `Store/Schema.swift`, after the `"v2-folders"` migration:

```swift
        migrator.registerMigration("v3-message-style") { db in
            try db.alter(table: "users") { t in
                t.add(column: "bubbleColor", .text)
                t.add(column: "textColor", .text)
                t.add(column: "font", .text)
            }
        }
```

- [ ] **Step 4: The style rule**

`ios/BijeKit/Sources/BijeKit/Presentation/MessageStyle.swift`:

```swift
import Foundation

/// A user's own bubble style (Réglages > Style de mes bulles), seen by everyone in that user's
/// bubbles. Colours are absolute (the same in light and dark mode), so the only readability rule is
/// the contrast between the two: WCAG AA (4.5:1), checked here and by the server.
public struct MessageStyle: Equatable, Sendable {
    public enum Typeface: String, CaseIterable, Sendable {
        /// The raw values are the server's `font` keys.
        case standard = "default"
        case rounded
        case serif
        case monospaced

        public var label: String {
            switch self {
            case .standard: "Standard"
            case .rounded: "Arrondie"
            case .serif: "Serif"
            case .monospaced: "Machine à écrire"
            }
        }
    }

    public var bubble: RGB
    public var text: RGB
    public var typeface: Typeface

    public init(bubble: RGB, text: RGB, typeface: Typeface = .standard) {
        self.bubble = bubble
        self.text = text
        self.typeface = typeface
    }

    /// The user's style, nil when they have none, or when the stored pair is malformed or unreadable
    /// (then the default bubble is drawn).
    public init?(user: UserRecord) {
        guard let bubble = user.bubbleColor.flatMap(RGB.init(hex:)),
              let text = user.textColor.flatMap(RGB.init(hex:)) else { return nil }
        self.init(bubble: bubble, text: text, typeface: user.font.flatMap(Typeface.init(rawValue:)) ?? .standard)
        guard isReadable else { return nil }
    }

    public var contrast: Double { Contrast.ratio(bubble, text) }
    public var isReadable: Bool { contrast >= Contrast.aaText }

    /// Ready-made styles offered first in the settings (all AA, checked by MessageStyleTests).
    public static let presets: [MessageStyle] = [
        preset("#1F4FFF", "#FFFFFF", .standard),
        preset("#FFD60A", "#1C1C1E", .rounded),
        preset("#34C759", "#000000", .standard),
        preset("#1C1C1E", "#FFFFFF", .serif),
        preset("#FF6B6B", "#000000", .rounded),
        preset("#6E3AFF", "#FFFFFF", .standard),
        preset("#E8F0FE", "#0B3D91", .monospaced),
    ]

    private static func preset(_ bubble: String, _ text: String, _ typeface: Typeface) -> MessageStyle {
        guard let bubble = RGB(hex: bubble), let text = RGB(hex: text) else { preconditionFailure("bad preset hex") }
        return MessageStyle(bubble: bubble, text: text, typeface: typeface)
    }
}

extension RGB {
    /// "#1F4FFF", the server's format (components clamped to 0...1).
    public var hex: String {
        func byte(_ component: Double) -> Int { Int((min(max(component, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}
```

- [ ] **Step 5: Request, error and action**

In `Models/Requests.swift`, add before `UpdateProfileRequest`:

```swift
public enum MessageStyleChange: Equatable, Sendable {
    case unchanged
    case set(MessageStyle)
    /// Back to the default bubbles.
    case reset
}

/// `{"bubble_color","text_color","font"}` of `PATCH /users/me`.
struct MessageStyleBody: Encodable {
    var bubbleColor: String
    var textColor: String
    var font: String

    init(_ style: MessageStyle) {
        bubbleColor = style.bubble.hex
        textColor = style.text.hex
        font = style.typeface.rawValue
    }
}
```

and replace `UpdateProfileRequest` with:

```swift
/// `PATCH /users/me`: `avatar_media_id: null` and `message_style: null` are sent explicitly to remove.
public struct UpdateProfileRequest: Encodable, Equatable, Sendable {
    public var displayName: String?
    public var avatar: AvatarChange
    public var messageStyle: MessageStyleChange

    public init(displayName: String? = nil, avatar: AvatarChange = .unchanged,
                messageStyle: MessageStyleChange = .unchanged) {
        self.displayName = displayName
        self.avatar = avatar
        self.messageStyle = messageStyle
    }

    enum CodingKeys: String, CodingKey {
        case displayName, avatarMediaId, messageStyle
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(displayName, forKey: .displayName)
        switch avatar {
        case .unchanged: break
        case .set(let id): try c.encode(id, forKey: .avatarMediaId)
        case .remove: try c.encodeNil(forKey: .avatarMediaId)
        }
        switch messageStyle {
        case .unchanged: break
        case .set(let style): try c.encode(MessageStyleBody(style), forKey: .messageStyle)
        case .reset: try c.encodeNil(forKey: .messageStyle)
        }
    }
}
```

In `Session/Validation.swift`, add:

```swift
/// The server is older than the feature (mixed versions during a rollout).
public enum FeatureUnavailable: Error, Equatable, Sendable {
    case messageStyle
}
```

and at the top of `UserFacingError.message(for:)`:

```swift
        if let error = error as? FeatureUnavailable {
            switch error {
            case .messageStyle: return "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour."
            }
        }
```

In `Session/LiveSession+Actions.swift`, in `// MARK: Profile and devices`, after `removeAvatar()`:

```swift
    /// nil goes back to the default bubbles. Everyone sees the change through `user.updated`.
    public func setMessageStyle(_ style: MessageStyle?) async throws {
        let change: MessageStyleChange = style.map { .set($0) } ?? .reset
        let user = try await api.updateProfile(UpdateProfileRequest(messageStyle: change))
        try store.save(users: [user])
        // A server older than styles ignores the field and answers without it.
        if style != nil, user.bubbleColor == nil { throw FeatureUnavailable.messageStyle }
    }
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd ios/BijeKit && swift test`
Expected: all tests pass, including the fixture decoding tests (the fixtures have no style keys).

- [ ] **Step 7: Build the app**

Run the app build command. Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 8: Commit**

```bash
git add ios/BijeKit/Sources ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift ios/BijeKit/Tests/BijeKitTests/MessageStyleTests.swift
git commit -m "feat(ios): message style model, storage and profile action

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 15: iOS — style settings and styled bubbles

Requires Task 14 (and Tasks 2, 3, 5 for the bubble code shown).

**Files:**
- Modify: `ios/Bije/Design/Theme.swift` (`MessageStyle.Typeface.design`, `RGB.init(_ color:)`)
- Modify: `ios/Bije/Design/MessageBubble.swift`, `ios/Bije/Design/MessageParts.swift` (`ReplyQuote`)
- Create: `ios/Bije/Screens/MessageStyleView.swift`
- Modify: `ios/Bije/Screens/SettingsView.swift`

**Interfaces:**
- Consumes: `MessageStyle`, `MessageStyle.Typeface`, `LiveSession.setMessageStyle(_:)` (Task 14), `Color(_ rgb:)` (Task 2), `InlineMarkdown.attributed` (Task 3).

- [ ] **Step 1: Theme helpers**

Append to `ios/Bije/Design/Theme.swift`:

```swift
extension MessageStyle.Typeface {
    var design: Font.Design {
        switch self {
        case .standard: .default
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

extension RGB {
    /// sRGB components of `color` in the current appearance, clamped (ColorPicker may give Display P3).
    init(_ color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func clamp(_ component: CGFloat) -> Double { min(max(Double(component), 0), 1) }
        self.init(red: clamp(red), green: clamp(green), blue: clamp(blue))
    }
}
```

- [ ] **Step 2: Styled bubbles**

In `ios/Bije/Design/MessageParts.swift`, in `ReplyQuote`:

1. Add after `let onOutgoing: Bool`:

```swift
    /// Text colour of a custom bubble style: the bar and the tint follow it.
    var customColor: Color? = nil
```

2. Replace `.fill(onOutgoing ? Theme.Palette.onBrand.opacity(0.8) : Theme.Palette.secondary)` with
   `.fill(customColor?.opacity(0.8) ?? (onOutgoing ? Theme.Palette.onBrand.opacity(0.8) : Theme.Palette.secondary))`
3. Replace `.background((onOutgoing ? Color.white : Color.primary).opacity(0.08),` with
   `.background((customColor ?? (onOutgoing ? Color.white : Color.primary)).opacity(0.08),`

In `ios/Bije/Design/MessageBubble.swift`:

1. Add after `private var showsAvatarColumn: Bool { ... }`:

```swift
    /// The author's own style (their Réglages), nil = the default colours. Unreadable pairs are
    /// already rejected by `MessageStyle(user:)`.
    private var style: MessageStyle? { row.author.flatMap(MessageStyle.init(user:)) }
    private var bubbleFill: Color {
        style.map { Color($0.bubble) } ?? (row.isMine ? Theme.Palette.bubbleOutgoing : Theme.Palette.bubbleIncoming)
    }
    private var textColor: Color { style.map { Color($0.text) } ?? (row.isMine ? Theme.Palette.onBrand : Color.primary) }
    /// Footer and « Message supprimé ».
    private var metaColor: Color {
        style.map { Color($0.text) } ?? (row.isMine ? Theme.Palette.onBrand : Theme.Palette.incomingMeta)
    }
```

2. In `bubble`, replace

```swift
        .foregroundStyle(row.isMine ? Theme.Palette.onBrand : Color.primary)
        .background(row.isMine ? Theme.Palette.bubbleOutgoing : Theme.Palette.bubbleIncoming,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
```

with

```swift
        .foregroundStyle(textColor)
        .fontDesign(style?.typeface.design)
        .background(bubbleFill, in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
```

3. In `bubble`, in both `ReplyQuote(reply: reply, onOutgoing: row.isMine)` calls (the tappable one and the plain one), add the argument: `ReplyQuote(reply: reply, onOutgoing: row.isMine, customColor: style.map { Color($0.text) })`.

4. In `content`, replace `.foregroundStyle(row.isMine ? Theme.Palette.onBrand : Theme.Palette.incomingMeta)` (deleted message) with `.foregroundStyle(metaColor)`; in `footer`, replace the same expression with `.foregroundStyle(metaColor)` and its comment with `// Solid colours, no opacity: default pairs checked by BrandColorTests, custom pairs by MessageStyle.`

- [ ] **Step 3: The settings screen**

`ios/Bije/Screens/MessageStyleView.swift`:

```swift
import BijeKit
import GRDB
import SwiftUI

/// Réglages > Style de mes bulles: bubble and text colours, typeface, live preview. Everyone sees
/// my bubbles with it; saving is refused below the AA contrast.
struct MessageStyleView: View {
    @Environment(LiveSession.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var bubble = Color(MessageStyle.presets[0].bubble)
    @State private var text = Color(MessageStyle.presets[0].text)
    @State private var typeface = MessageStyle.Typeface.standard
    @State private var hasCustomStyle = false
    @State private var loaded = false
    @State private var busy = false
    @State private var error: String?

    private var draft: MessageStyle { MessageStyle(bubble: RGB(bubble), text: RGB(text), typeface: typeface) }

    var body: some View {
        Form {
            Section { preview }
            Section("Modèles") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Spacing.m) {
                        ForEach(Array(MessageStyle.presets.enumerated()), id: \.offset) { index, preset in
                            Button { apply(preset) } label: {
                                Text("Aa")
                                    .font(.headline)
                                    .fontDesign(preset.typeface.design)
                                    .foregroundStyle(Color(preset.text))
                                    .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
                                    .background(Color(preset.bubble), in: Circle())
                                    .overlay(Circle().stroke(Color.primary.opacity(0.15)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Modèle \(index + 1)")
                        }
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                }
            }
            Section("Couleurs") {
                ColorPicker("Fond de la bulle", selection: $bubble, supportsOpacity: false)
                ColorPicker("Texte", selection: $text, supportsOpacity: false)
            }
            Section("Police") {
                Picker("Police", selection: $typeface) {
                    ForEach(MessageStyle.Typeface.allCases, id: \.self) { face in
                        Text(face.label).fontDesign(face.design).tag(face)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section {
                if !draft.isReadable {
                    Text("Contraste insuffisant : choisis un texte plus clair ou plus foncé que le fond.")
                        .foregroundStyle(Theme.Palette.failure)
                }
                Button("Enregistrer") { save(draft) }
                    .disabled(busy || !draft.isReadable)
                    .accessibilityIdentifier("messageStyle.save")
                if hasCustomStyle {
                    Button("Revenir au style par défaut", role: .destructive) { save(nil) }.disabled(busy)
                }
            } footer: {
                Text("Tout le monde verra tes messages avec ce style.")
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
        }
        .navigationTitle("Style de mes bulles")
        .navigationBarTitleDisplayMode(.inline)
        .errorAlert($error)
        .task {
            guard !loaded else { return }
            loaded = true
            let id = live.me
            let me = (try? live.store.reader.read { db in try Queries.user(db, id: id) }) ?? nil
            if let me, let current = MessageStyle(user: me) {
                apply(current)
                hasCustomStyle = true
            }
        }
    }

    private var preview: some View {
        Text(InlineMarkdown.attributed("Coucou, on se voit **samedi** ?"))
            .font(Theme.Typography.messageBody)
            .fontDesign(typeface.design)
            .foregroundStyle(text)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(bubble, in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("Aperçu : Coucou, on se voit samedi ?")
    }

    private func apply(_ style: MessageStyle) {
        bubble = Color(style.bubble)
        text = Color(style.text)
        typeface = style.typeface
    }

    private func save(_ style: MessageStyle?) {
        busy = true
        run(reportingTo: $error) {
            defer { busy = false }
            try await live.setMessageStyle(style)
            dismiss()
        }
    }
}

#Preview("Style") {
    NavigationStack { MessageStyleView() }.environment(PreviewData.session())
}
```

In `ios/Bije/Screens/SettingsView.swift`, after the `Section("Profil") { ... }`, add:

```swift
                Section("Mes messages") {
                    NavigationLink {
                        MessageStyleView()
                    } label: {
                        Label("Style de mes bulles", systemImage: "paintpalette")
                    }
                    .accessibilityIdentifier("settings.messageStyle")
                }
```

- [ ] **Step 4: Build and check**

Run `cd ios && xcodegen generate`, then the app build command. Expected: `** BUILD SUCCEEDED **`. Manual check against a server with Task 13, two accounts: Réglages > « Style de mes bulles » → pick the yellow model, « Arrondie », Enregistrer; my bubbles turn yellow with dark rounded text on both phones, in light and dark mode, including reply quotes and the footer; choose white text on the yellow background → « Contraste insuffisant » and Enregistrer is disabled; « Revenir au style par défaut » restores the blue bubbles everywhere. Against a server without Task 13, Enregistrer shows « Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour. ».

- [ ] **Step 5: Commit**

```bash
git add ios/Bije/Design/Theme.swift ios/Bije/Design/MessageBubble.swift ios/Bije/Design/MessageParts.swift ios/Bije/Screens/MessageStyleView.swift ios/Bije/Screens/SettingsView.swift
git commit -m "feat(ios): message style settings and styled bubbles

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 16: Server — @mentions of members break through mute

**Files:**
- Create: `server/src/mentions.rs`
- Modify: `server/src/lib.rs`, `server/src/ai/context.rs` (`mentions_bot` reuses the shared rule), `server/src/push/fanout.rs`
- Test: `server/tests/push_test.rs` (new test)
- Modify: `docs/superpowers/research/2026-09-30-server-api.md` (section 7)

**Interfaces:**
- Produces: `mentions::mentioned(body: &str, names: &[&str]) -> Vec<usize>` (indices into `names`), shared by the bot trigger and the push fan-out; Task 17 mirrors the same rule in Swift (`Mentions.ranges`).
- Behaviour: a new message that mentions a human member (`@` + their display name, rule below) notifies that member's devices even when the conversation is muted for them, with the title `"<author> te mentionne dans <group>"` (`"<author> te mentionne"` in a direct conversation); a device active on the WebSocket still gets no push. Everything else (including `@ia`) is unchanged.

The mention rule: `@` at the start of the text or after a non-word character (not a letter, digit or `_`), then a member's display name compared case-insensitively, then the end of the text, a non-word character, or a `.` not followed by a word character. Where several names match at the same `@` (« Marie » and « Marie Claire »), the longest wins.

- [ ] **Step 1: Write the failing tests**

`server/src/mentions.rs` starts with its tests (the implementation comes in Step 3):

```rust
#[cfg(test)]
mod tests {
    use super::*;

    const NAMES: [&str; 5] = ["Léa", "Marie", "Marie Claire", "Tom", "ia"];

    fn names_in(body: &str) -> Vec<&'static str> {
        mentioned(body, &NAMES).into_iter().map(|i| NAMES[i]).collect()
    }

    #[test]
    fn finds_members_with_the_bot_rules() {
        assert_eq!(names_in("@Léa tu viens ?"), ["Léa"]);
        assert_eq!(names_in("salut @léa et @TOM!"), ["Léa", "Tom"]);
        assert_eq!(names_in("demande à @ia."), ["ia"]);
        assert_eq!(names_in("(@Tom)"), ["Tom"]);
        assert_eq!(names_in("@Tom @tom"), ["Tom"], "once per name");
        assert!(names_in("écris à bob@tom.fr").is_empty());
        assert!(names_in("@Tommy").is_empty());
        assert!(names_in("@ian").is_empty());
        assert!(names_in("pas de mention").is_empty());
    }

    #[test]
    fn longest_name_wins_at_one_at_sign() {
        assert_eq!(names_in("@Marie Claire on t'attend"), ["Marie Claire"]);
        assert_eq!(names_in("@Marie Claire et @Marie"), ["Marie Claire", "Marie"]);
        assert_eq!(names_in("@Marie Clairement"), ["Marie"], "« Marie Claire » must end at a word boundary");
    }
}
```

Append to `server/tests/push_test.rs`:

```rust
#[tokio::test]
async fn a_mention_notifies_even_a_muted_member_with_a_mention_title() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let marie = app.register("Marie").await;
    let marie_claire = app.register("Marie Claire").await;
    for (s, t) in [(&bob, "tok-bob"), (&carol, "tok-carol"), (&marie, "tok-marie"), (&marie_claire, "tok-mc")] {
        set_token(&app, s, t).await;
    }
    let conv = app.create_group(&alice, "Vacances",
        &[bob.user_id, carol.user_id, marie.user_id, marie_claire.user_id]).await;
    for muted in [&bob, &carol] {
        app.auth_put(muted, &format!("/conversations/{conv}/mute"))
            .json(&json!({ "muted_until": "2099-01-01T00:00:00Z" })).send().await.unwrap();
    }

    app.send_text(&alice, conv, "@bob et @Marie Claire, on part à 8h").await;
    app.push.wait_for(3, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    let sent = app.push.sent();
    let title = |token: &str| sent.iter().find(|n| n.device_token == token).map(|n| n.alert.as_ref().unwrap().title.clone());
    assert_eq!(title("tok-bob").as_deref(), Some("Alice te mentionne dans Vacances"), "muted but mentioned");
    assert_eq!(title("tok-mc").as_deref(), Some("Alice te mentionne dans Vacances"));
    assert_eq!(title("tok-marie").as_deref(), Some("Alice dans Vacances"), "« Marie Claire » is not « Marie »");
    assert_eq!(title("tok-carol"), None, "muted and not mentioned");
    assert_eq!(sent.len(), 3);
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd server && cargo test --test push_test a_mention_notifies_even_a_muted_member_with_a_mention_title`
Expected: FAIL (`wait_for(3)` panics with 2 pushes: Bob is muted, and the titles are the plain ones). The unit tests in `mentions.rs` are not compiled until Step 3 declares the module.

- [ ] **Step 3: Implement the shared rule**

Put this above the `#[cfg(test)]` block of `server/src/mentions.rs`:

```rust
//! `@Name` mentions in message bodies, shared by the bot trigger (`@ia`) and the push fan-out.
//! A mention is `@` at the start or after a non-word character, then a name compared
//! case-insensitively, then the end, a non-word character, or a `.` ending the sentence
//! (`@Léa.` yes, `@lea.fr` no). Where several names match at one `@`, the longest wins.
//! The app highlights mentions with the same rule (BijeKit `Mentions`).

fn is_word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

fn ends_at_boundary(after: &str) -> bool {
    match after.chars().next() {
        None => true,
        // "@ia." ending a sentence is a mention, "@ia.fr" is not.
        Some('.') => after[1..].chars().next().is_none_or(|c| !is_word_char(c)),
        Some(c) => !is_word_char(c),
    }
}

/// Indices into `names` of the names mentioned in `body`, each once, in order of first mention.
pub fn mentioned(body: &str, names: &[&str]) -> Vec<usize> {
    let lower = body.to_lowercase();
    let mut candidates: Vec<(usize, String)> = names
        .iter()
        .enumerate()
        .map(|(i, name)| (i, name.to_lowercase()))
        .filter(|(_, name)| !name.is_empty())
        .collect();
    candidates.sort_by(|a, b| b.1.len().cmp(&a.1.len()));
    let mut found = Vec::new();
    for (at, _) in lower.match_indices('@') {
        if lower[..at].chars().next_back().is_some_and(is_word_char) {
            continue;
        }
        let rest = &lower[at + 1..];
        let hit = candidates
            .iter()
            .find(|(_, name)| rest.starts_with(name.as_str()) && ends_at_boundary(&rest[name.len()..]));
        if let Some((index, _)) = hit {
            if !found.contains(index) {
                found.push(*index);
            }
        }
    }
    found
}
```

In `server/src/lib.rs`, add `pub mod mentions;` after `pub mod messages;`.

In `server/src/ai/context.rs`, delete `fn is_word_char` and replace the body of `mentions_bot` (keep its doc comment and its unit test unchanged):

```rust
pub fn mentions_bot(body: &str) -> bool {
    !crate::mentions::mentioned(body, &[crate::dto::BOT_HANDLE]).is_empty()
}
```

- [ ] **Step 4: Mentions in the push fan-out**

In `server/src/push/fanout.rs`:

1. Add after `build_alert`:

```rust
/// Title of the notification for someone mentioned in the message.
pub fn build_mention_title(author: &str, conversation_kind: &str, conversation_title: Option<&str>) -> String {
    match (conversation_kind, conversation_title) {
        ("group", Some(t)) => format!("{author} te mentionne dans {t}"),
        _ => format!("{author} te mentionne"),
    }
}
```

2. Add `muted` to `Recipient`:

```rust
#[derive(sqlx::FromRow)]
struct Recipient {
    device_id: Uuid,
    user_id: Uuid,
    apns_token: String,
    muted: bool,
}
```

3. In `new_message`, replace everything from `let recipients = ...` to the end of the function (its final `Ok(())` included) with:

```rust
    let recipients = sqlx::query_as::<_, Recipient>(
        "SELECT d.id AS device_id, d.user_id, d.apns_token,
                (m.muted_until IS NOT NULL AND m.muted_until > now()) AS muted
         FROM members m
         JOIN users u ON u.id = m.user_id AND u.kind = 'human'
         JOIN devices d ON d.user_id = m.user_id AND d.apns_token IS NOT NULL
         WHERE m.conversation_id = $1 AND m.user_id <> $2",
    )
    .bind(message.conversation_id)
    .bind(message.author_id)
    .fetch_all(&state.db)
    .await?;
    // Human members mentioned by display name (same rule as @ia).
    let names: Vec<(Uuid, String)> = sqlx::query_as(
        "SELECT u.id, u.display_name FROM members m JOIN users u ON u.id = m.user_id AND u.kind = 'human'
         WHERE m.conversation_id = $1 AND m.user_id <> $2",
    )
    .bind(message.conversation_id)
    .bind(message.author_id)
    .fetch_all(&state.db)
    .await?;
    let name_refs: Vec<&str> = names.iter().map(|(_, name)| name.as_str()).collect();
    let mentioned: std::collections::HashSet<Uuid> =
        crate::mentions::mentioned(&message.body, &name_refs).into_iter().map(|i| names[i].0).collect();

    let (title, body) = build_alert(&author_name, &conv_kind, conv_title.as_deref(), &message.kind, &message.body);
    let mention_title = build_mention_title(&author_name, &conv_kind, conv_title.as_deref());
    for r in recipients {
        let is_mention = mentioned.contains(&r.user_id);
        // A mention breaks through mute; otherwise a muted conversation stays silent.
        if r.muted && !is_mention {
            continue;
        }
        if state.presence.is_device_active(r.device_id, ONLINE_FRESHNESS) {
            continue; // the WebSocket poke is enough
        }
        let badge = badge_for(state, r.user_id).await?;
        deliver(state, r.device_id, PushNotification {
            device_token: r.apns_token,
            alert: Some(Alert { title: if is_mention { mention_title.clone() } else { title.clone() }, body: body.clone() }),
            badge,
            thread_id: Some(message.conversation_id.to_string()),
            conversation_id: Some(message.conversation_id),
            silent: false,
        })
        .await;
    }
    Ok(())
```

4. In the unit test module, add:

```rust
    #[test]
    fn mention_titles() {
        assert_eq!(build_mention_title("Alice", "group", Some("Vacances")), "Alice te mentionne dans Vacances");
        assert_eq!(build_mention_title("Alice", "direct", None), "Alice te mentionne");
    }
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: all green, including `mention_detection` in `ai::context` (same behaviour for `@ia`) and the existing push tests (a muted member without mention still gets nothing).

- [ ] **Step 6: Update the contract**

In `docs/superpowers/research/2026-09-30-server-api.md`, section 7, after the « Title: … » paragraph, add:

```markdown
Mentions: a member is mentioned by `@` + their display name (case-insensitive; `@` at the start or after a non-word character; the name followed by the end, a non-word character or a sentence-ending `.`; the longest matching name wins, so `@Marie Claire` is not `@Marie`). A mentioned member's devices are notified even if the conversation is muted for them, with the title `"<author> te mentionne dans <group title>"` (direct: `"<author> te mentionne"`); devices active on the WS still get nothing. Mentions are not stored: they are read from the text at send time, and `@ia` keeps triggering the bot as before.
```

- [ ] **Step 7: Commit**

```bash
git add server/src/mentions.rs server/src/lib.rs server/src/ai/context.rs server/src/push/fanout.rs server/tests/push_test.rs docs/superpowers/research/2026-09-30-server-api.md
git commit -m "feat(server): @mentions notify members even when muted

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 17: iOS — « @ » suggestions in the composer and highlighted mentions

Requires Task 15 (`MessageBubble.style`) and the context-menu fix. Works on any server (an older one only lacks the mention push).

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/Mentions.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/MentionsTests.swift`
- Modify: `ios/Bije/Design/MessageParts.swift` (`MentionSuggestions`), `ios/Bije/Design/MessageBubble.swift` (`mentionNames`, `bodyText`), `ios/Bije/Screens/ConversationView.swift` (suggestions, names)
- Modify: `docs/backlog.md` (the batch is done)

**Interfaces:**
- Consumes: the server rule of Task 16 (mirrored, not called).
- Produces: `Mentions.ranges(in: String, names: [String]) -> [Range<String.Index>]`; `MentionComposer.query(in:) -> String?`, `MentionComposer.suggestions(for:names:) -> [String]`, `MentionComposer.complete(_:with:) -> String`; `MessageBubble(mentionNames: [String])`.

- [ ] **Step 1: Write the failing test**

`ios/BijeKit/Tests/BijeKitTests/MentionsTests.swift`:

```swift
import XCTest
@testable import BijeKit

final class MentionsTests: XCTestCase {
    private let names = ["Léa", "Marie", "Marie Claire", "Tom", "ia"]

    private func mentioned(_ text: String) -> [String] {
        Mentions.ranges(in: text, names: names).map { String(text[$0]) }
    }

    /// Same cases as the server's `mentions::tests`.
    func testFindsMentionsWithTheServerRules() {
        XCTAssertEqual(mentioned("@Léa tu viens ?"), ["@Léa"])
        XCTAssertEqual(mentioned("salut @léa et @TOM!"), ["@léa", "@TOM"])
        XCTAssertEqual(mentioned("demande à @ia."), ["@ia"])
        XCTAssertEqual(mentioned("(@Tom)"), ["@Tom"])
        XCTAssertEqual(mentioned("@Marie Claire et @Marie"), ["@Marie Claire", "@Marie"], "the longest name wins")
        XCTAssertEqual(mentioned("@Marie Clairement"), ["@Marie"])
        XCTAssertEqual(mentioned("écris à bob@tom.fr"), [])
        XCTAssertEqual(mentioned("@Tommy"), [])
        XCTAssertEqual(mentioned("@ian"), [])
    }

    func testComposerQuery() {
        XCTAssertEqual(MentionComposer.query(in: "Salut @"), "")
        XCTAssertEqual(MentionComposer.query(in: "Salut @Ma"), "Ma")
        XCTAssertEqual(MentionComposer.query(in: "@Marie Cl"), "Marie Cl")
        XCTAssertNil(MentionComposer.query(in: "Salut"))
        XCTAssertNil(MentionComposer.query(in: "mail bob@tom"), "inside a word")
        XCTAssertNil(MentionComposer.query(in: "@Léa\nça va"))
    }

    func testSuggestionsIgnoreCaseAndAccents() {
        XCTAssertEqual(MentionComposer.suggestions(for: "", names: names), ["ia", "Léa", "Marie", "Marie Claire", "Tom"])
        XCTAssertEqual(MentionComposer.suggestions(for: "lea", names: names), ["Léa"])
        XCTAssertEqual(MentionComposer.suggestions(for: "cla", names: names), ["Marie Claire"], "a later word matches too")
        XCTAssertEqual(MentionComposer.suggestions(for: "Marie C", names: names), ["Marie Claire"])
        XCTAssertEqual(MentionComposer.suggestions(for: "Léa ", names: names), [], "a completed mention closes the list")
    }

    func testCompletionReplacesTheQuery() {
        XCTAssertEqual(MentionComposer.complete("Salut @ma", with: "Marie Claire"), "Salut @Marie Claire ")
        XCTAssertEqual(MentionComposer.complete("Salut", with: "Tom"), "Salut")
    }
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd ios/BijeKit && swift test --filter MentionsTests`
Expected: build error `cannot find 'Mentions' in scope`.

- [ ] **Step 3: Implement**

`ios/BijeKit/Sources/BijeKit/Presentation/Mentions.swift`:

```swift
import Foundation

/// `@Name` mentions, same rule as the server (`server/src/mentions.rs`): `@` at the start or after a
/// non-word character, a member's display name (case-insensitive), then the end, a non-word character
/// or a sentence-ending `.`; the longest name wins where several match at one `@`.
public enum Mentions {
    /// Ranges of the mentions of `names` in `text`, `@` included.
    public static func ranges(in text: String, names: [String]) -> [Range<String.Index>] {
        let candidates = names.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        var result: [Range<String.Index>] = []
        var searchFrom = text.startIndex
        while let at = text[searchFrom...].firstIndex(of: "@") {
            searchFrom = text.index(after: at)
            if at > text.startIndex, isWordChar(text[text.index(before: at)]) { continue }
            for name in candidates {
                guard let match = text.range(of: name, options: [.caseInsensitive, .anchored],
                                             range: searchFrom..<text.endIndex),
                      endsAtBoundary(text[match.upperBound...]) else { continue }
                result.append(at..<match.upperBound)
                searchFrom = match.upperBound
                break
            }
        }
        return result
    }

    static func isWordChar(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    private static func endsAtBoundary(_ after: Substring) -> Bool {
        guard let next = after.first else { return true }
        if next == "." { return after.dropFirst().first.map { !isWordChar($0) } ?? true }
        return !isWordChar(next)
    }
}

/// The « @ » list of the composer. The caret is assumed at the end of the text (SwiftUI's TextField
/// does not expose it), which is where one types a mention.
public enum MentionComposer {
    public static let maxSuggestions = 5

    /// What follows the last `@` that can start a mention (not inside a word such as an e-mail
    /// address, no line break, at most 40 characters); nil when no mention is being typed.
    public static func query(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at > text.startIndex, Mentions.isWordChar(text[text.index(before: at)]) { return nil }
        let query = String(text[text.index(after: at)...])
        guard !query.contains(where: \.isNewline), query.count <= 40 else { return nil }
        return query
    }

    /// Names that start with `query`, or have a later word that does (case and accents ignored),
    /// sorted, at most `maxSuggestions`.
    public static func suggestions(for query: String, names: [String]) -> [String] {
        let wanted = fold(query)
        return names
            .filter { name in
                let folded = fold(name)
                return wanted.isEmpty || folded.hasPrefix(wanted)
                    || folded.split(separator: " ").contains { $0.hasPrefix(wanted) }
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .prefix(maxSuggestions)
            .map { $0 }
    }

    /// Replaces the mention being typed with `@<name> `.
    public static func complete(_ text: String, with name: String) -> String {
        guard query(in: text) != nil, let at = text.lastIndex(of: "@") else { return text }
        return String(text[..<at]) + "@" + name + " "
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
    }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd ios/BijeKit && swift test --filter MentionsTests`
Expected: 4 tests pass.

- [ ] **Step 5: Highlight mentions in bubbles**

In `ios/Bije/Design/MessageBubble.swift`:

1. Add after `var isHighlighted = false`:

```swift
    /// Display names of the conversation's members (me included), highlighted when mentioned.
    var mentionNames: [String] = []
```

2. In `content`, replace `Text(InlineMarkdown.attributed(message.body))` with `Text(bodyText)`.

3. Add after `metaColor`:

```swift
    /// Bold/italic markers applied, then mentions marked: the accent colour on a default incoming
    /// bubble (AA there, see BrandColorTests); on my blue bubble or a custom style, where a blue would
    /// not be readable, an underline in the text colour.
    private var bodyText: AttributedString {
        var text = InlineMarkdown.attributed(message.body)
        guard !mentionNames.isEmpty else { return text }
        let plain = String(text.characters)
        let coloured = style == nil && !row.isMine
        for range in Mentions.ranges(in: plain, names: mentionNames) {
            let lower = text.characters.index(text.startIndex,
                                              offsetBy: plain.distance(from: plain.startIndex, to: range.lowerBound))
            let upper = text.characters.index(lower, offsetBy: plain.distance(from: range.lowerBound, to: range.upperBound))
            if coloured {
                text[lower..<upper].foregroundColor = Theme.Palette.accent
            } else {
                text[lower..<upper].underlineStyle = Text.LineStyle(pattern: .solid)
            }
        }
        return text
    }
```

- [ ] **Step 6: Suggestions in the composer**

Append to `ios/Bije/Design/MessageParts.swift` (before the `#Preview`):

```swift
/// Members offered after « @ » in the composer.
struct MentionSuggestions: View {
    let names: [String]
    let onPick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(names, id: \.self) { name in
                Button { onPick(name) } label: {
                    HStack(spacing: Theme.Spacing.s) {
                        Image(systemName: name == BotUser.displayName ? "sparkles" : "at")
                            .foregroundStyle(Theme.Palette.accent)
                        Text(name).foregroundStyle(Color.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.Spacing.l)
                    .frame(minHeight: Theme.Size.minTapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Mentionner \(name)")
            }
        }
        .accessibilityIdentifier("composer.mentions")
    }
}
```

In `ios/Bije/Screens/ConversationView.swift`:

1. Add after `typingText`:

```swift
    /// Every member's name, me included: mentions of me are highlighted too.
    private var memberNames: [String] { details?.members.map(\.displayName) ?? [] }

    /// The « @ » list: other members (the bot included) matching what follows the last « @ ».
    private var mentionSuggestions: [String] {
        guard details?.isGroup == true, editing == nil, let query = MentionComposer.query(in: draft) else { return [] }
        let others = (details?.members ?? []).filter { $0.member.userId != live.me }.map(\.displayName)
        return MentionComposer.suggestions(for: query, names: others)
    }
```

2. In `bottomBar`, right before `ComposerView(text: $draft, ...)`, add:

```swift
            if !mentionSuggestions.isEmpty {
                MentionSuggestions(names: mentionSuggestions) { name in
                    draft = MentionComposer.complete(draft, with: name)
                }
            }
```

3. In `bubble(_:_:)`, add the argument after `isHighlighted: highlightedId == row.id` in the list's `MessageBubble(...)`:

```swift
            isHighlighted: highlightedId == row.id,
            mentionNames: memberNames)
```

(i.e. the call now ends with these two lines instead of `isHighlighted: highlightedId == row.id)`.)

- [ ] **Step 7: Build and check**

Run the app build command. Expected: `** BUILD SUCCEEDED **`. Manual check, group with Léa, Marie Claire and ia: type « Salut @ » → the list shows the other members and ia; type « @cla » → only « Marie Claire »; tap it → the field reads « Salut @Marie Claire  » ready to type; send → in the bubble « @Marie Claire » is underlined (my blue bubble); in Léa's incoming bubble mentioning « @Justin » it is in the accent colour, readable in light and dark mode. With Marie Claire's phone locked and the group muted, the mention arrives as « Justin te mentionne dans … » (needs Task 16 on the server).

- [ ] **Step 8: Close the batch in the backlog**

Replace the whole content of `docs/backlog.md` with:

```markdown
# Backlog des idées (groupe « Improve Bije »)

Idées remontées par les utilisateurs le 2026-10-03, triées par taille. « S » = quelques heures,
« M » = un à deux jours, « L » = un plan à part entière (design + plan + implémentation).

## Fait (lot 1, `docs/superpowers/plans/archive/2026-10-03-backlog-batch-1.md`)

- Bouton « flèche vers le bas » avec le nombre de nouveaux messages (Gerard).
- Toucher la citation d'une réponse fait défiler jusqu'au message d'origine, surligné (Gerard).
- Barre « n messages non lus » à l'endroit où on s'était arrêté (Justin).
- Couleur stable par personne pour les noms dans les groupes (Justin).
- Gras / italique (`**gras**`, `__italique__`, `*italique*`, `_italique_`) dans les bulles (Gerard).
- N'importe quel emoji en réaction, via « + » dans la palette (Gerard).
- Message « X a rejoint la conversation » (Gerard).
- Dossiers personnels de conversations, vue « Dossiers » / « Récents » (Rob).
- Style de ses bulles : fond, texte, police, contraste vérifié (Gerard).
- Mentionner quelqu'un avec `@` : suggestions, mise en évidence, notification même en sourdine (Justin).

## Grandes (L) — demandent un plan

| Idée | Qui | Notes |
|---|---|---|
| GIF | Rob | Nécessite un fournisseur (Tenor ou Giphy, clé API) ou l'envoi de GIF depuis la photothèque. |
| Messages vocaux, transcrits et résumés par l'IA | Gerard | Enregistrement et lecture dans l'app, stockage comme les photos, transcription par Whisper sur le serveur maison. |
| Conversations publiques à rejoindre (annuaire) | Gerard | Nouvelle notion de visibilité des groupes et de droits. |
| App de bureau ou interface web | Gerard | Le plus gros chantier : un client complet. Une web app minimale réutilisant l'API et le WebSocket existants est la voie la plus courte. |

## En cours

- Ligne qui s'affiche à l'envers après une réaction (« debugger le système de réaction »).
```

(If the « En cours » item has been closed on the branch by then, keep the branch's version of that section.)

- [ ] **Step 9: Commit**

```bash
git add ios/BijeKit/Sources/BijeKit/Presentation/Mentions.swift ios/BijeKit/Tests/BijeKitTests/MentionsTests.swift ios/Bije/Design/MessageParts.swift ios/Bije/Design/MessageBubble.swift ios/Bije/Screens/ConversationView.swift docs/backlog.md
git commit -m "feat(ios): @mention suggestions in the composer and highlighted mentions

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

## Order and release notes

Tasks run in the order given. Server tasks (1, 8, 10, 13, 16) are each deployable on their own and come before the iOS tasks that use them (7, 9, 11–12, 14–15, 17). The iOS tasks also work against the server version before them (the feature is hidden, a French error is shown, or only the mention push is missing), so TestFlight and the server may ship in any order. Tasks 4, 5, 6, 7, 9 and 17 all edit `ConversationView.swift` and must run in that order, after the context-menu fix is committed.
