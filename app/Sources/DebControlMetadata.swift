import Foundation

/// Read-only package metadata; declared dependencies are not proof that a tweak
/// will load. Only bounded, uncompressed or gzip control archives are supported.
struct DebControlMetadata {
    enum Failure: LocalizedError {
        case unsupported
        var errorDescription: String? { L("This DEB control compression is not supported for inspection.") }
    }
    var package = ""
    var version = ""
    var architecture = ""
    var depends = ""

    static func read(_ url: URL) throws -> Self {
        var output = sayo_buf()
        let result = sayo_deb_control(url.path, &output)
        defer { sayo_buf_free(&output) }
        if result == -2 { throw Failure.unsupported }
        guard result == 0, let bytes = output.data, output.len > 0, output.len <= 65536,
              let text = String(data: Data(bytes: bytes, count: output.len), encoding: .utf8),
              !text.unicodeScalars.contains(where: { $0.value == 0 }) else { throw SayoError(L("Invalid DEB control metadata")) }
        return try parse(text)
    }

    static func parse(_ text: String) throws -> Self {
        var fields: [String: String] = [:]
        var previous: String?
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            guard !raw.unicodeScalars.contains(where: { $0.value < 32 && $0.value != 9 }) else { throw SayoError(L("Invalid DEB control metadata")) }
            if raw.isEmpty { previous = nil; continue }
            if raw.first == " " || raw.first == "\t" {
                if let previous, fields[previous] != nil {
                    fields[previous, default: ""] += " " + raw.trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            guard let colon = raw.firstIndex(of: ":") else { throw SayoError(L("Invalid DEB control metadata")) }
            let key = raw[..<colon].lowercased()
            guard !key.isEmpty, key.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }),
                  fields[key] == nil else { throw SayoError(L("Invalid DEB control metadata")) }
            fields[key] = raw[raw.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            previous = key
        }
        let result = Self(package: fields["package"] ?? "", version: fields["version"] ?? "",
                          architecture: fields["architecture"] ?? "", depends: fields["depends"] ?? "")
        guard !result.package.isEmpty, !result.version.isEmpty else { throw SayoError(L("Invalid DEB control metadata")) }
        return result
    }
}
