import XCTest
@testable import SayoSign

@MainActor
final class PluginSetTests: XCTestCase {
    func testPersistenceAndInvalidAssetsDoNotOverwriteSet() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("one.dylib")
        try Data([1, 2]).write(to: original)
        let saved = try SigningAssets.store(original)
        defer { try? FileManager.default.removeItem(at: saved.deletingLastPathComponent()) }
        let url = root.appendingPathComponent("sets.json")
        let store = PluginSetStore(url: url)
        try store.save(name: " Work ", files: [saved])
        let item = try XCTUnwrap(store.sets.first)
        XCTAssertEqual(item.name, "Work")
        XCTAssertEqual(try store.resolve(item), [saved])
        XCTAssertTrue(store.references.contains(SigningAssets.key(saved)))
        XCTAssertThrowsError(try store.save(name: "Work", files: [original]))
        XCTAssertEqual(store.sets, [item])
        try store.save(name: "work", files: [saved])
        XCTAssertEqual(store.sets.count, 1)
        XCTAssertEqual(store.sets.first?.id, item.id)
        let reload = PluginSetStore(url: url)
        XCTAssertEqual(reload.sets, store.sets)
        let corrupt = Data("invalid".utf8)
        try corrupt.write(to: url)
        let broken = PluginSetStore(url: url)
        XCTAssertTrue(broken.unreadable)
        XCTAssertThrowsError(try broken.save(name: "New", files: [saved]))
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }
}
