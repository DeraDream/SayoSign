import XCTest
@testable import SayoSign

final class PluginInspectionTests: XCTestCase {
    func testDuplicateContentAndFrameworkLayouts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.dylib"), b = root.appendingPathComponent("b.dylib")
        try Data("same".utf8).write(to: a); try Data("same".utf8).write(to: b)
        XCTAssertEqual(try PluginDuplicates.matches(a, among: [a, b]), [b])
        try Data("different".utf8).write(to: b)
        XCTAssertTrue(try PluginDuplicates.matches(a, among: [a, b]).isEmpty)
    }

    func testDependencyHintsAreConservative() {
        let plugins = [URL(fileURLWithPath: "/plugins/Example.framework"), URL(fileURLWithPath: "/plugins/Other.dylib")]
        XCTAssertEqual(PluginInspection.dependencyStatus("/System/Library/Frameworks/UIKit.framework/UIKit", library: plugins), .system)
        XCTAssertEqual(PluginInspection.dependencyStatus("@rpath/CydiaSubstrate.framework/CydiaSubstrate", library: plugins), .hook)
        XCTAssertEqual(PluginInspection.dependencyStatus("/usr/lib/libsubstrate.dylib", library: plugins), .hook)
        XCTAssertEqual(PluginInspection.dependencyStatus("@rpath/fake-substrate.dylib", library: plugins), .unresolved)
        XCTAssertEqual(PluginInspection.dependencyStatus("@rpath/Example.framework/Example", library: plugins), .inLibrary)
        XCTAssertEqual(PluginInspection.dependencyStatus("@rpath/missing.dylib", library: plugins), .unresolved)
    }

    func testMachOArchitecturesAndDependencies() throws {
        func word(_ value: UInt32) -> Data {
            Data([UInt8(value & 255), UInt8((value >> 8) & 255), UInt8((value >> 16) & 255), UInt8((value >> 24) & 255)])
        }
        let dependency = Data("@rpath/Example.dylib\0".utf8)
        let commandSize = UInt32(24 + dependency.count)
        var bytes = Data()
        for value in [UInt32(0xfeedfacf), 0x0100000c, 2, 6, 1, commandSize, 0, 0] { bytes.append(word(value)) }
        for value in [UInt32(0xc), commandSize, 24, 0, 0, 0] { bytes.append(word(value)) }
        bytes.append(dependency)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dylib")
        defer { try? FileManager.default.removeItem(at: url) }
        try bytes.write(to: url)
        let result = try PluginInspection.inspect(url)
        XCTAssertEqual(result.architectures, ["arm64e"])
        XCTAssertEqual(result.dependencies, ["@rpath/Example.dylib"])
        try Data(bytes.prefix(40)).write(to: url)
        XCTAssertThrowsError(try PluginInspection.inspect(url))
    }
}
