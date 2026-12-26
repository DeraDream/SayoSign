import Foundation

/// Small, bounded HTTP/1 request parser for the opt-in LAN upload service.
/// No pipelining, chunked bodies, multipart parsing, or filesystem routes.
struct WirelessRequest {
    static let headerLimit = 16 * 1024
    static let uploadLimit: Int64 = 4 * 1024 * 1024 * 1024
    let method: String
    let target: String
    let headers: [String: String]
    let length: Int64

    struct Failure: Error { let status: Int; let message: String }

    static func parse(_ data: Data) throws -> (WirelessRequest, Data)? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > headerLimit { throw Failure(status: 431, message: "Request headers are too large.") }
            return nil
        }
        guard end.lowerBound <= headerLimit else { throw Failure(status: 431, message: "Request headers are too large.") }
        guard let text = String(data: data[..<end.lowerBound], encoding: .ascii) else {
            throw Failure(status: 400, message: "Invalid request headers.")
        }
        let lines = text.components(separatedBy: "\r\n")
        let first = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, ["HTTP/1.0", "HTTP/1.1"].contains(String(first[2])),
              ["GET", "POST"].contains(String(first[0])), first[1].hasPrefix("/") else {
            throw Failure(status: 400, message: "Invalid request.")
        }
        var headers: [String: String] = [:]
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw Failure(status: 400, message: "Invalid header.") }
            let key = String(line[..<colon]).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, key.unicodeScalars.allSatisfy(allowed.contains), headers[key] == nil,
                  !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
                throw Failure(status: 400, message: "Invalid or repeated header.")
            }
            headers[key] = value
        }
        guard headers["transfer-encoding"] == nil, headers["expect"] == nil else {
            throw Failure(status: 400, message: "Unsupported request framing.")
        }
        var length: Int64 = 0
        if let raw = headers["content-length"] {
            guard !raw.isEmpty, raw.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int64(raw) else {
                throw Failure(status: 400, message: "Invalid content length.")
            }
            length = number
        } else if first[0] == "POST" {
            throw Failure(status: 411, message: "Content length is required.")
        }
        guard length <= uploadLimit else { throw Failure(status: 413, message: "The maximum file size is 4 GB.") }
        if first[0] == "GET", length != 0 { throw Failure(status: 400, message: "Unexpected request body.") }
        return (WirelessRequest(method: String(first[0]), target: String(first[1]), headers: headers, length: length),
                Data(data[end.upperBound...]))
    }

    func acceptsOrigin(authority: String) -> Bool {
        guard headers["host"] == authority else { return false }
        if let origin = headers["origin"], origin != "http://" + authority { return false }
        // Cross-origin forms cannot set this header, and we never grant CORS preflights.
        return method != "POST" || headers["x-sayosign-transfer"] == "1"
    }

    var session: String? {
        headers["cookie"]?.split(separator: ";").compactMap { item -> String? in
            let pair = item.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            return pair.count == 2 && pair[0] == "sayo_transfer" ? String(pair[1]) : nil
        }.first
    }

    static func filename(_ encoded: String?) -> String? {
        guard let name = safeFilename(encoded), name.lowercased().hasSuffix(".ipa") else { return nil }
        return name
    }

    static func frameworkArchiveFilename(_ encoded: String?) -> String? {
        guard let name = safeFilename(encoded), name.lowercased().hasSuffix(".framework.zip"),
              name.count > ".framework.zip".count else { return nil }
        return name
    }

    static func pluginFilename(_ encoded: String?) -> String? {
        guard let name = safeFilename(encoded), [".deb", ".dylib"].contains(where: { name.lowercased().hasSuffix($0) }) else { return nil }
        return name
    }

    private static func safeFilename(_ encoded: String?) -> String? {
        guard let encoded, let name = encoded.removingPercentEncoding,
              !name.isEmpty, name.utf8.count <= 180,
              !name.contains("/"), !name.contains("\\"),
              !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return nil }
        return name
    }
}

struct WirelessTransferRecord: Identifiable, Codable, Sendable {
    enum Stage: String, Codable, Sendable { case uploading, importing, imported, failed }
    let id: UUID
    let name: String
    let total: Int64
    var received: Int64 = 0
    var stage: Stage = .uploading
    var error: String?
    var active: Bool { stage == .uploading || stage == .importing }
    /// A successful plugin import belongs to a different root page than an IPA.
    var importedDestinationKey: String {
        let value = name.lowercased()
        if value.hasSuffix(".deb") || value.hasSuffix(".dylib") || value.hasSuffix(".framework.zip") {
            return "Added to plugin library"
        }
        return "Added to library"
    }
}

/// Per-service limits; a restart rotates both the access code and all cookies.
struct WirelessAccess {
    private var attempts: [Date] = []
    private var sessions: [String: Date] = [:]

    mutating func authenticate(_ code: String, expected: String, now: Date = Date()) throws -> String {
        attempts.removeAll { now.timeIntervalSince($0) >= 60 }
        guard attempts.count < 10 else {
            throw WirelessRequest.Failure(status: 429, message: "Too many attempts. Try again in one minute.")
        }
        attempts.append(now)
        guard code == expected else { throw WirelessRequest.Failure(status: 401, message: "Incorrect access code.") }
        sessions = sessions.filter { now.timeIntervalSince($0.value) < 1800 }
        if sessions.count >= 4, let oldest = sessions.min(by: { $0.value < $1.value })?.key { sessions[oldest] = nil }
        let token = UUID().uuidString + UUID().uuidString
        sessions[token] = now
        return token
    }

    mutating func permits(_ token: String?, now: Date = Date()) -> Bool {
        guard let token, let last = sessions[token], now.timeIntervalSince(last) < 1800 else { return false }
        sessions[token] = now
        return true
    }
}
