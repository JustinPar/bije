import XCTest
@testable import BijeKit

/// Polls (docs/superpowers/specs/2026-10-17-polls-design.md): shared rules, decoding, and my votes in the store.
final class PollTests: XCTestCase {
    private struct Cases: Decodable {
        struct Validation: Decodable { let question: String; let options: [String]; let ok: Bool; let kept: [String]? }
        struct Voters: Decodable { let count: Int; let label: String }
        struct Result: Decodable { let votes: [Int]; let closed: Bool; let winners: [Int]; let widths: [Double] }
        let validation: [Validation]
        let voters: [Voters]
        let results: [Result]
    }

    /// `QUESTION_n` and `OPTION_n` stand for n times « a ».
    private func expand(_ text: String) -> String {
        for prefix in ["QUESTION_", "OPTION_"] where text.hasPrefix(prefix) {
            if let n = Int(text.dropFirst(prefix.count)) { return String(repeating: "a", count: n) }
        }
        return text
    }

    private func cases() throws -> Cases {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/polls.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    /// Shared cases (`contract/cases/polls.json`, read by the server and every client).
    func testSharedCases() throws {
        let cases = try cases()
        XCTAssertFalse(cases.validation.isEmpty)
        for item in cases.validation {
            let kept = PollRules.validate(question: expand(item.question), options: item.options.map(expand))
            XCTAssertEqual(kept != nil, item.ok, "\(item.question) \(item.options)")
            if item.ok { XCTAssertEqual(kept, item.kept?.map(expand)) }
        }
        for item in cases.voters {
            XCTAssertEqual(PollRules.votersLabel(item.count), item.label)
        }
        for item in cases.results {
            let got = PollRules.results(votes: item.votes, closed: item.closed)
            XCTAssertEqual(got.winners, item.winners)
            for (width, expected) in zip(got.widths, item.widths) { XCTAssertEqual(width, expected, accuracy: 0.001) }
        }
    }

    func testVotingAndClosing() {
        XCTAssertEqual(PollRules.toggled([], optionId: "a", multiple: false), ["a"])
        XCTAssertEqual(PollRules.toggled(["a"], optionId: "b", multiple: false), ["b"])
        XCTAssertEqual(PollRules.toggled(["a"], optionId: "a", multiple: false), [])
        XCTAssertEqual(PollRules.toggled(["a"], optionId: "b", multiple: true), ["a", "b"])
        XCTAssertEqual(PollRules.toggled(["a", "b"], optionId: "a", multiple: true), ["b"])
        let now = Make.t0
        let open = PollDTO(question: "Où ?", options: [PollOptionDTO(id: "a", text: "Pizza")])
        XCTAssertFalse(PollRules.isClosed(open, now: now))
        var closed = open
        closed.closedAt = now
        XCTAssertTrue(PollRules.isClosed(closed, now: now))
        var past = open
        past.closesAt = now.addingTimeInterval(-60)
        XCTAssertTrue(PollRules.isClosed(past, now: now))
        XCTAssertTrue(PollRules.canAdd(" Tacos ", to: open))
        XCTAssertFalse(PollRules.canAdd("pizza", to: open))
    }

    /// Lengths in code points, like the server: 51 « é » written as « e » + accent are 102, too long for an answer.
    func testLengthsCountCodePoints() {
        let decomposed = String(repeating: "e\u{301}", count: 51)
        XCTAssertEqual(decomposed.count, 51)
        XCTAssertNil(PollRules.validate(question: "Q ?", options: [decomposed, "B"]))
        XCTAssertFalse(PollRules.canAdd(decomposed, to: PollDTO(question: "Q ?", options: [])))
        XCTAssertNotNil(PollRules.validate(question: "Q ?", options: [String(repeating: "e\u{301}", count: 50), "B"]))
    }

    func testDatesAndPreview() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Paris"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 17, hour: 10)))
        let at = { (day: Int, hour: Int, minute: Int) in
            calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
        }
        XCTAssertEqual(PollRules.closesLabel(at(17, 21, 0), now: now, calendar: calendar), "Se termine aujourd’hui à 21 h")
        XCTAssertEqual(PollRules.closesLabel(at(18, 9, 30), now: now, calendar: calendar), "Se termine demain à 9 h 30")
        XCTAssertEqual(PollRules.closesLabel(at(24, 21, 0), now: now, calendar: calendar), "Se termine le 24/10 à 21 h")
        XCTAssertEqual(PollRules.closePresets(now: now, calendar: calendar).map(\.label),
                       ["Jamais", "Dans 1 heure", "Ce soir", "Demain", "Dans une semaine"])
        XCTAssertFalse(PollRules.closePresets(now: at(17, 20, 30), calendar: calendar).map(\.label).contains("Ce soir"))
        XCTAssertTrue(PollRules.closeDateIsValid(now.addingTimeInterval(300), now: now))
        XCTAssertFalse(PollRules.closeDateIsValid(now.addingTimeInterval(120), now: now))
        XCTAssertEqual(Queries.previewText(kind: "poll", body: "📊 Sondage : Où dîner ?\n• Pizza\n(Mets Bije à jour pour voter.)",
                                           deleted: false), "📊 Où dîner ?")
    }

    func testFixturesDecode() throws {
        let poll = try XCTUnwrap(try Fixture.decode(MessageDTO.self, "poll_message").poll)
        XCTAssertEqual(poll.options.map(\.text), ["Pizza", "Sushis", "Tacos"])
        XCTAssertEqual(poll.myVotes, [poll.options[0].id])
        XCTAssertNotNil(poll.closesAt)
        XCTAssertNotNil(poll.options[2].addedBy)
        let secret = try XCTUnwrap(try Fixture.decode(MessageDTO.self, "poll_message_anonymous").poll)
        XCTAssertTrue(secret.options.allSatisfy { $0.voters == nil })
        XCTAssertNotNil(secret.closedAt)
        XCTAssertNil(try Fixture.decode(MessageDTO.self, "message").poll)
    }

    /// Shared events carry no `myVotes`: the stored ones stay; `poll.voted` (private) replaces them.
    func testStoreKeepsMyVotes() throws {
        let store = try Store.inMemory()
        var message = Make.message("p1", in: "g", seq: 1)
        message.kind = "poll"
        message.poll = PollDTO(question: "Où ?", anonymous: true, voterCount: 1,
                               options: [PollOptionDTO(id: "o1", text: "Pizza", votes: 1, voters: nil)], myVotes: ["o1"])
        try store.applySnapshot(Make.snapshot(messages: [message]), cursor: 10)
        var shared = message
        shared.poll?.myVotes = nil
        shared.poll?.voterCount = 2
        XCTAssertEqual(try store.apply(events: [Make.event(11, .messageUpdated(shared), conversation: "g")], cursor: 11, me: Make.me), .applied)
        var stored = try store.reader.read { db in try MessageRecord.fetchOne(db, key: "p1") }
        XCTAssertEqual(stored?.poll?.voterCount, 2)
        XCTAssertEqual(stored?.poll?.myVotes, ["o1"])
        let voted = Make.event(12, .pollVoted(PollVotedPayload(messageId: "p1", optionIds: [])), conversation: nil)
        XCTAssertEqual(try store.apply(events: [voted], cursor: 12, me: Make.me), .applied)
        stored = try store.reader.read { db in try MessageRecord.fetchOne(db, key: "p1") }
        XCTAssertEqual(stored?.poll?.myVotes, [])
    }
}
