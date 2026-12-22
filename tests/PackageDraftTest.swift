// swiftc app/Sources/PackageDraft.swift tests/PackageDraftTest.swift -o /tmp/package-draft-test
import Foundation

struct SayoError: Error { init(_ text: String) {} }
func L(_ key: String) -> String { key }

@main
struct PackageDraftTest {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Original.app")
        let copy = root.appendingPathComponent("Copy.app")
        try fm.createDirectory(at: source.appendingPathComponent("en.lproj"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleExecutable": "app", "CFBundleIdentifier": "dev.example.app",
                                   "CFBundleURLTypes": [["CFBundleURLName": "sample"]], "Keep": [1, 2, 3],
                                   "Old": "remove", "Flag": false, "Ratio": 1.5, "Count": 1]
        let original = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try original.write(to: source.appendingPathComponent("Info.plist"))
        try Data([0]).write(to: source.appendingPathComponent("app"))
        try Data([1]).write(to: source.appendingPathComponent("en.lproj/Localizable.strings"))
        try Data([2]).write(to: source.appendingPathComponent("old.png"))
        try fm.copyItem(at: source, to: copy)
        try PackageDraft().apply(to: copy, metadata: .init())
        precondition((try? Data(contentsOf: copy.appendingPathComponent("Info.plist"))) == original)
        let parsed = try PackageDraft.info(in: source)
        precondition(PackageDraft.Field.read(parsed["Flag"]!)?.kind == .boolean)
        precondition(PackageDraft.Field.read(parsed["Count"]!)?.kind == .integer)
        precondition(PackageDraft.Field.read(parsed["Ratio"]!)?.kind == .real)
        for key in ["", "a\n", "Keep", "CFBundleExecutable", "CFBundleExecutable~ipad", "CFBundleName-iphoneos", "CFBundleIdentifier", "CFBundleIcons~ipad", "CFBundleURLTypes"] {
            precondition(!PackageDraft.editable(key, in: parsed))
        }
        var draft = PackageDraft()
        draft.properties = ["Old": .init(kind: .removed), "Flag": .init(kind: .boolean, flag: true),
                            "Count": .init(kind: .integer, text: "42"), "Ratio": .init(kind: .real, text: "0.75"),
                            "Message": .init(text: "演示")]
        try draft.change("en.lproj/Localizable.strings", to: .replace(Data([8, 9])))
        try draft.change("old.png", to: .remove)
        try draft.apply(to: copy, metadata: .init(name: " Test ", identifier: "dev.example.copy", version: "1.2", build: "3",
                                                  minimumOS: "16.0", fileSharing: true, removeSchemes: true))
        let output = try PackageDraft.info(in: copy)
        precondition(output["Message"] as? String == "演示" && output["Keep"] as? [Int] == [1, 2, 3])
        precondition(output["Count"] as? Int == 42 && output["Flag"] as? Bool == true && output["Ratio"] as? Double == 0.75)
        precondition(output["CFBundleName"] as? String == "Test" && output["CFBundleDisplayName"] as? String == "Test")
        precondition(output["CFBundleIdentifier"] as? String == "dev.example.copy" && output["UIFileSharingEnabled"] as? Bool == true)
        precondition(output["Old"] == nil && output["CFBundleURLTypes"] == nil)
        precondition(!fm.fileExists(atPath: copy.appendingPathComponent("old.png").path))
        precondition((try? Data(contentsOf: copy.appendingPathComponent("en.lproj/Localizable.strings"))) == Data([8, 9]))
        precondition((try? Data(contentsOf: source.appendingPathComponent("Info.plist"))) == original)
        precondition((try? Data(contentsOf: source.appendingPathComponent("old.png"))) == Data([2]))
        precondition((try? Data(contentsOf: source.appendingPathComponent("en.lproj/Localizable.strings"))) == Data([1]))

        func mustFail(_ operation: () throws -> Void) {
            do { try operation(); preconditionFailure("Unexpectedly accepted invalid edit") } catch {}
        }
        for invalid in ["NaN", "1e999", "infinity", ""] {
            mustFail { _ = try PackageDraft.Field(kind: .real, text: invalid).value() }
        }
        mustFail { _ = try PackageDraft.Field(kind: .integer, text: "3.2").value() }
        mustFail { try draft.change("test.png", to: .replace(Data(count: PackageDraft.maxReplacement + 1))) }
        try fm.createSymbolicLink(at: copy.appendingPathComponent("escape"), withDestinationURL: source)
        try fm.createSymbolicLink(at: copy.appendingPathComponent("linked.png"), withDestinationURL: source.appendingPathComponent("old.png"))
        for path in ["../Original.app/old.png", "/old.png", "escape/old.png", "linked.png", "Info.plist", "app", "", "x//y.txt"] {
            var bad = PackageDraft()
            try bad.change(path, to: .remove)
            mustFail { try bad.apply(to: copy) }
        }
        var bad = PackageDraft()
        bad.properties["CFBundleExecutable"] = .init(text: "something else")
        mustFail { try bad.apply(to: copy) }
        precondition(!PackageDraft.canChange("Frameworks/Other.framework/asset.png", executable: "app"))
        precondition(!PackageDraft.canChange("app.txt", executable: "app.txt"))
        precondition(fm.fileExists(atPath: source.appendingPathComponent("old.png").path))
        print("PASS")
    }
}
