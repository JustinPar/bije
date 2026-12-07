import XCTest
@testable import BijeKit

final class PhotoSourceTests: XCTestCase {
    func testCameraAccessSteps() {
        XCTAssertEqual(CameraAccess.step(for: .authorized), .open)
        XCTAssertEqual(CameraAccess.step(for: .notDetermined), .ask)
        XCTAssertEqual(CameraAccess.step(for: .denied), .explainDenied)
        XCTAssertEqual(CameraAccess.step(for: .restricted), .explainDenied)
    }
}
