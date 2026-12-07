import XCTest
@testable import BijeKit

/// The app's store never falls back on memory nor touches the file it could not open (#287).
final class StoreOpeningTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("bije-opening-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testOpensAnOnDiskStoreThatKeepsItsData() throws {
        let url = directory.appendingPathComponent("bije.sqlite")
        try StoreOpening.open(at: url).get().setMeta(.cursor, "7")
        XCTAssertEqual(try StoreOpening.open(at: url).get().cursor(), 7)
    }

    func testAnUnreadableFileFailsAndIsLeftAsItWas() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("bije.sqlite")
        let bytes = Data(repeating: 0x42, count: 8192)
        try bytes.write(to: url)

        guard case .failure(let failure) = StoreOpening.open(at: url) else {
            return XCTFail("a file that is not a database must not open")
        }
        XCTAssertFalse(failure.description.isEmpty)
        XCTAssertEqual(failure.sqliteCode, 26, "SQLITE_NOTADB")
        XCTAssertEqual(try Data(contentsOf: url), bytes, "the file is never deleted nor rewritten")
    }

    func testAPathThatCannotHoldTheFileFails() throws {
        // A regular file where the store's folder should be.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let blocker = directory.appendingPathComponent("blocked")
        try Data("x".utf8).write(to: blocker)

        guard case .failure = StoreOpening.open(at: blocker.appendingPathComponent("bije.sqlite")) else {
            return XCTFail("the store must not open")
        }
        XCTAssertEqual(try Data(contentsOf: blocker), Data("x".utf8))
    }

    /// The error screen shows only the SQLite code: the full error may hold the file path (with the account
    /// name on a Mac) and SQL, which stay in the private log.
    func testTheShownSummaryHoldsOnlyTheSQLiteCode() {
        XCTAssertEqual(StoreOpeningFailure(description: "SQLite error 26: /Users/someone/x.sqlite", sqliteCode: 26).summary,
                       "Code SQLite 26")
        XCTAssertNil(StoreOpeningFailure(description: "/Users/someone/x.sqlite: Not a directory").summary)
    }
}
