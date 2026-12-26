import XCTest
@testable import SayoSign

final class PluginSelectionTests: XCTestCase {
    func testPackageVersionsAndComponentsAreSelectedAtomically() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        var saved: [URL] = []
        defer { for file in saved { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
        func asset(_ name: String) throws -> URL {
            let source = root.appendingPathComponent(name)
            try Data([1, 2, 3]).write(to: source)
            let file = try SigningAssets.store(source)
            saved.append(file)
            return file
        }
        let a = try asset("a.dylib"), b = try asset("b.dylib"), next = try asset("new.dylib")
        let metadata = [
            SigningAssets.key(a): PluginMetadata(group: "", version: "1", package: "Example"),
            SigningAssets.key(b): PluginMetadata(group: "", version: "1", package: "Example"),
            SigningAssets.key(next): PluginMetadata(group: "", version: "2", package: "Example")
        ]
        let choices = PluginSelectionLogic.choices(files: [a, b, next], metadata: metadata)
        let v1 = try XCTUnwrap(choices.first { $0.version == "1" })
        let v2 = try XCTUnwrap(choices.first { $0.version == "2" })
        XCTAssertEqual(Set(v1.files), Set([a, b]))
        let chosen = try PluginSelectionLogic.toggle(v1, current: [], metadata: metadata)
        XCTAssertTrue(PluginSelectionLogic.isSelected(v1, in: chosen))
        XCTAssertTrue(PluginSelectionLogic.replacesVersion(v2, current: chosen, metadata: metadata))
        let switched = try PluginSelectionLogic.toggle(v2, current: chosen, metadata: metadata)
        XCTAssertEqual(switched, [next])
        XCTAssertTrue(try PluginSelectionLogic.toggle(v2, current: switched, metadata: metadata).isEmpty)
        try FileManager.default.removeItem(at: next)
        XCTAssertThrowsError(try PluginSelectionLogic.toggle(v2, current: chosen, metadata: metadata))
        XCTAssertEqual(Set(chosen), Set([a, b]), "Failure must not alter the caller's draft")
    }

    func testSameFilenameCannotSilentlyReplaceAnotherPlugin() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("same.dylib")
        try Data([1]).write(to: source)
        let a = try SigningAssets.store(source), b = try SigningAssets.store(source)
        defer {
            try? FileManager.default.removeItem(at: a.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: b.deletingLastPathComponent())
        }
        let choice = try XCTUnwrap(PluginSelectionLogic.choices(files: [b], metadata: [:]).first)
        XCTAssertThrowsError(try PluginSelectionLogic.toggle(choice, current: [a], metadata: [:]))
    }
}
