import Foundation

/// A single byte range. Unknown units, malformed and multipart requests fall
/// back to a full response; a valid range beyond EOF yields 416.
struct InstallPayload {
    let bytes: Range<Int64>
    let size: Int64
    let status: Int

    init(size: Int64, range: String?) {
        self.size = size
        guard let range, let requested = Self.parse(range, size: size) else {
            bytes = 0..<size
            status = 200
            return
        }
        bytes = requested
        status = requested.isEmpty ? 416 : 206
    }

    private static func parse(_ header: String, size: Int64) -> Range<Int64>? {
        let value = header.trimmingCharacters(in: .whitespaces).lowercased()
        guard value.hasPrefix("bytes=") else { return nil }
        let parts = value.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        func number(_ part: Substring) -> Int64? {
            guard part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int64(part)
        }
        if parts[0].isEmpty {
            guard let suffix = number(parts[1]) else { return nil }
            return max(0, size - suffix)..<size
        }
        guard let start = number(parts[0]) else { return nil }
        let last: Int64
        if parts[1].isEmpty { last = Int64.max }
        else if let end = number(parts[1]), end >= start { last = end }
        else { return nil }
        guard start < size else { return size..<size }
        return start..<(min(last, size - 1) + 1)
    }

    var length: Int64 { bytes.upperBound - bytes.lowerBound }
    var header: Data {
        let reason = status == 200 ? "OK" : status == 206 ? "Partial Content" : "Range Not Satisfiable"
        var lines = ["HTTP/1.1 \(status) \(reason)", "Content-Type: application/octet-stream",
                     "Accept-Ranges: bytes", "Content-Length: \(length)", "Cache-Control: no-store", "Connection: close"]
        if status == 206 { lines.append("Content-Range: bytes \(bytes.lowerBound)-\(bytes.upperBound - 1)/\(size)") }
        if status == 416 { lines.append("Content-Range: bytes */\(size)") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }
}

/// Keep self-update background ownership until the whole file has been sent,
/// including when iOS fetches it in overlapping or out-of-order ranges.
struct InstallCoverage {
    private var ranges: [Range<Int64>] = []
    private var size: Int64 = 0

    mutating func record(_ payload: InstallPayload) -> Bool {
        guard payload.length > 0 else { return false }
        if size != payload.size { ranges.removeAll(); size = payload.size }
        var span = payload.bytes
        var pending: [Range<Int64>] = []
        for part in ranges {
            if part.upperBound < span.lowerBound || part.lowerBound > span.upperBound { pending.append(part) }
            else { span = min(span.lowerBound, part.lowerBound)..<max(span.upperBound, part.upperBound) }
        }
        if span == 0..<size { ranges.removeAll(); return true }
        if pending.count < 128 { pending.append(span) }
        ranges = pending
        return false
    }
}

enum InstallCompatibility {
    // A previously re-signed copy of SayoSign can have a different ID from
    // the release IPA. Only guard against unrelated apps inheriting its ID.
    static func wouldReplaceHost(source: String?, target: String, installed: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard let installed, let source, installed.caseInsensitiveCompare(target) == .orderedSame else { return false }
        return source.caseInsensitiveCompare(installed) != .orderedSame && source.caseInsensitiveCompare("dev.murk.sayosign") != .orderedSame
    }

    static func validIdentifier(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count < 512 && !id.hasPrefix(".") && !id.hasSuffix(".") && !id.contains("..") &&
        id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46 }
    }

    static func supports(_ minimum: String, current: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        if minimum.isEmpty { return true }
        let parts = minimum.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        guard parts.count <= 3, numbers.count == parts.count, numbers.allSatisfy({ $0 >= 0 }) else { return false }
        return ![current.majorVersion, current.minorVersion, current.patchVersion].lexicographicallyPrecedes(numbers)
    }
}
