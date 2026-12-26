import XCTest
@testable import SayoSign

final class DebControlMetadataTests: XCTestCase {
    func testParsesDeclaredFieldsAndFoldedDependencies() throws {
        let info = try DebControlMetadata.parse("Package: dev.example.tweak\r\nVersion: 2.1\r\nArchitecture: iphoneos-arm\r\nDepends: a (>= 1),\r\n b\r\nDescription: test\r\n")
        XCTAssertEqual(info.package, "dev.example.tweak")
        XCTAssertEqual(info.version, "2.1")
        XCTAssertEqual(info.architecture, "iphoneos-arm")
        XCTAssertEqual(info.depends, "a (>= 1), b")
    }

    func testRejectsMissingDuplicateAndControlCharacters() {
        XCTAssertThrowsError(try DebControlMetadata.parse("Package: a\n"))
        XCTAssertThrowsError(try DebControlMetadata.parse("Package: a\nPackage: b\nVersion: 1\n"))
        XCTAssertThrowsError(try DebControlMetadata.parse("Package: a\u{0}b\nVersion: 1\n"))
        XCTAssertThrowsError(try DebControlMetadata.parse("Package: a\nNot a field\nVersion: 1\n"))
    }
}
