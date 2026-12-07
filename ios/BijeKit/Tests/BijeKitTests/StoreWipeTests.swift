import Foundation
import GRDB
import XCTest
@testable import BijeKit

/// #306: after a logout, the account's messages are gone from the files themselves (`bije.sqlite` and its WAL),
/// not only from the tables.
final class StoreWipeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("bije-wipe-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The bytes of the database file and of its WAL.
    private func rawBytes(_ url: URL) -> Data {
        var data = Data()
        for path in [url.path, url.path + "-wal"] {
            if let bytes = FileManager.default.contents(atPath: path) { data.append(bytes) }
        }
        return data
    }

    func testAWipedMessageNoLongerAppearsInTheFiles() throws {
        let url = directory.appendingPathComponent("bije.sqlite")
        let store = try Store.onDisk(at: url)
        let secret = "Le code du portail est 4271-BIJE-\(UUID().uuidString)"
        // Enough rows to fill several pages, as an account with some history.
        let messages = (1...200).map { Make.message("m\($0)", in: "g", seq: Int64($0), body: "\(secret) n°\($0)") }
        try store.applySnapshot(Make.snapshot(messages: messages), cursor: 200)
        _ = try store.enqueueText(conversationId: "g", body: "\(secret) en attente", replyToId: nil, authorId: Make.me)
        XCTAssertNotNil(rawBytes(url).range(of: Data(secret.utf8)), "the test sees the text before the wipe")

        try store.wipeAll()

        XCTAssertNil(rawBytes(url).range(of: Data(secret.utf8)), "nothing left in bije.sqlite nor bije.sqlite-wal")
        let count = try store.reader.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM messages") }
        XCTAssertEqual(count, 0)
    }

    /// In the app, the wipe's commit wakes the screens' `ValueObservation`s, which read on the pool's reader
    /// connections: the compaction waits for them instead of failing busy and leaving the old frames in the WAL.
    func testTheWipeEmptiesTheFilesWhileAReaderIsOpen() throws {
        let url = directory.appendingPathComponent("bije.sqlite")
        let store = try Store.onDisk(at: url)
        let secret = "Le code de l'alarme est 9930-BIJE-\(UUID().uuidString)"
        let messages = (1...200).map { Make.message("m\($0)", in: "g", seq: Int64($0), body: "\(secret) n°\($0)") }
        try store.applySnapshot(Make.snapshot(messages: messages), cursor: 200)
        XCTAssertNotNil(rawBytes(url).range(of: Data(secret.utf8)))

        let reading = DispatchSemaphore(value: 0)
        let done = expectation(description: "reader done")
        DispatchQueue.global().async {
            _ = try? store.reader.read { db -> Int? in
                let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM messages")
                reading.signal()
                Thread.sleep(forTimeInterval: 0.3)   // a screen still reading while the wipe runs
                return count
            }
            done.fulfill()
        }
        reading.wait()

        try store.wipeAll()
        wait(for: [done], timeout: 5)

        XCTAssertNil(rawBytes(url).range(of: Data(secret.utf8)), "nothing left in bije.sqlite nor bije.sqlite-wal")
        XCTAssertNil(try store.meta(.needsCompaction))
    }

    /// A compaction that failed is retried when the store opens again (next launch).
    func testAFailedCompactionIsRetriedAtTheNextOpening() throws {
        let url = directory.appendingPathComponent("bije.sqlite")
        let store = try Store.onDisk(at: url)
        try store.setMeta(.needsCompaction, "1")
        let reopened = try Store.onDisk(at: url)
        XCTAssertNil(try reopened.meta(.needsCompaction))
        _ = store
    }

    func testTheStoreOpensWithSecureDelete() throws {
        let store = try Store.onDisk(at: directory.appendingPathComponent("bije.sqlite"))
        let writing = try store.writer.write { db in try Int.fetchOne(db, sql: "PRAGMA secure_delete") }
        let reading = try store.reader.read { db in try Int.fetchOne(db, sql: "PRAGMA secure_delete") }
        XCTAssertEqual(writing, 1)
        XCTAssertEqual(reading, 1)
    }

    /// The store keeps working after the wipe (the next account logs in right after).
    func testTheStoreWritesAgainAfterTheWipe() throws {
        let store = try Store.onDisk(at: directory.appendingPathComponent("bije.sqlite"))
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)]), cursor: 1)
        try store.wipeAll()
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m2", in: "g", seq: 2)]), cursor: 2)
        let ids = try store.reader.read { db in try String.fetchAll(db, sql: "SELECT id FROM messages") }
        XCTAssertEqual(ids, ["m2"])
    }
}
