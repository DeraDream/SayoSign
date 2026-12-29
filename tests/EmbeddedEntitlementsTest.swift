// swiftc app/Sources/EmbeddedEntitlements.swift tests/EmbeddedEntitlementsTest.swift -o /tmp/embedded-entitlements-test
import Foundation

@main
struct EmbeddedEntitlementsTest {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let expo = root.appendingPathComponent("EXConstants.bundle")
        try fm.createDirectory(at: expo, withIntermediateDirectories: true)
        let config = expo.appendingPathComponent("app.config")
        try Data(#"{"ios":{"associatedDomains":["applinks:example.org"]}}"#.utf8).write(to: config)
        let suggestion = EmbeddedEntitlements.suggestion(in: root)!
        let parsed = try PropertyListSerialization.propertyList(from: suggestion.data, format: nil) as! [String: Any]
        precondition((parsed["com.apple.developer.associated-domains"] as? [String]) == ["applinks:example.org"])
        let embedded = root.appendingPathComponent("SayoSign-entitlements.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: ["example": true], format: .xml, options: 0)
        try data.write(to: embedded)
        precondition(EmbeddedEntitlements.suggestion(in: root)?.source == "SayoSign-entitlements.plist")
        try fm.removeItem(at: embedded)
        try fm.removeItem(at: config)
        try fm.createSymbolicLink(at: config, withDestinationURL: embedded)
        precondition(EmbeddedEntitlements.suggestion(in: root) == nil)
        try fm.removeItem(at: config)
        try Data(#"{"ios":{"associatedDomains":[]}}"#.utf8).write(to: config)
        precondition(EmbeddedEntitlements.suggestion(in: root) == nil)
        print("Embedded entitlements tests passed")
    }
}
