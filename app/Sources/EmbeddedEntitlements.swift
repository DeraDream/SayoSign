import Foundation

/// Optional, untrusted suggestions from an unsigned app, never an authorization.
enum EmbeddedEntitlements {
    struct Suggestion {
        let source: String
        let data: Data
        let display: String
    }

    private static func read(_ root: URL, components: [String]) -> Data? {
        var url = root
        for component in components {
            url.appendPathComponent(component)
            guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
                  values.isSymbolicLink == false else { return nil }
        }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 1_048_576,
              let data = try? Data(contentsOf: url), data.count <= 1_048_576 else { return nil }
        return data
    }

    static func suggestion(in root: URL) -> Suggestion? {
        let filename = "SayoSign-entitlements.plist"
        if let data = read(root, components: [filename]),
           let value = try? PropertyListSerialization.propertyList(from: data, format: nil),
           let dictionary = value as? [String: Any], !dictionary.isEmpty,
           let xml = try? PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0),
           let display = String(data: xml, encoding: .utf8) {
            return Suggestion(source: filename, data: data, display: display)
        }
        let path = ["EXConstants.bundle", "app.config"]
        guard let data = read(root, components: path),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let ios = json["ios"] as? [String: Any],
              let domains = ios["associatedDomains"] as? [String],
              !domains.isEmpty, domains.count <= 100,
              domains.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 512 }),
              let plist = try? PropertyListSerialization.data(fromPropertyList: ["com.apple.developer.associated-domains": domains], format: .xml, options: 0),
              let display = String(data: plist, encoding: .utf8) else { return nil }
        return Suggestion(source: path.joined(separator: "/"), data: plist, display: display)
    }
}
