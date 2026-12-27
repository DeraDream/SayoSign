import AVFoundation
import Foundation
import Network
import Security
import UIKit

enum LocalCA {
    static let caTag = "dev.murk.sayosign.localca".data(using: .utf8)!
    static let leafTag = "dev.murk.sayosign.localhost".data(using: .utf8)!
    static let leafLabel = "SayoSign localhost"
    static var caFile: URL { Paths.support.appendingPathComponent("LocalCA.cer") }
    static var leafFile: URL { Paths.support.appendingPathComponent("localhost.cer") }

    static func key(tag: Data) -> SecKey? {
        let q: [String: Any] = [kSecClass as String: kSecClassKey,
                                kSecAttrApplicationTag as String: tag,
                                kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                kSecReturnRef as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let k = out else { return nil }
        return (k as! SecKey)
    }

    static func makeKey(tag: Data) throws -> SecKey {
        if tag == leafTag { SecItemDelete([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag] as CFDictionary) }
        let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                    kSecAttrKeySizeInBits as String: 2048,
                                    kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: true,
                                                                    kSecAttrApplicationTag as String: tag,
                                                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]]
        var err: Unmanaged<CFError>?
        guard let k = SecKeyCreateRandomKey(attrs as CFDictionary, &err) else {
            throw SayoError(L("Cannot create key") + ": " + (err?.takeRetainedValue().localizedDescription ?? ""))
        }
        return k
    }

    static func publicDER(_ key: SecKey) -> Data? {
        guard let pub = SecKeyCopyPublicKey(key) else { return nil }
        return SecKeyCopyExternalRepresentation(pub, nil) as Data?
    }

    static func sign(_ key: SecKey, _ data: Data) -> Data? {
        SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, data as CFData, nil) as Data?
    }

    static func buildCert(serial: UInt64, issuer: String, subject: String, days: Int, pub: Data, issuerPub: Data, ca: Bool,
                          dns: String?, ip: String?, signer: SecKey) -> Data? {
        let now = Int64(Date().timeIntervalSince1970)
        var tbs = sayo_buf()
        let rc = pub.withUnsafeBytes { p in
            issuerPub.withUnsafeBytes { ip2 in
                sayo_x509_tbs(serial, issuer, subject, "SayoSign", now - 86400, now + Int64(days) * 86400,
                              p.bindMemory(to: UInt8.self).baseAddress, pub.count,
                              ip2.bindMemory(to: UInt8.self).baseAddress, issuerPub.count,
                              ca ? 1 : 0, dns, ip, &tbs)
            }
        }
        guard rc == 0, let tp = tbs.data else { sayo_buf_free(&tbs); return nil }
        let tbsData = Data(bytes: tp, count: tbs.len)
        sayo_buf_free(&tbs)
        guard let sig = sign(signer, tbsData) else { return nil }
        var cert = sayo_buf()
        let frc = tbsData.withUnsafeBytes { t in
            sig.withUnsafeBytes { s in
                sayo_x509_finish(t.bindMemory(to: UInt8.self).baseAddress, tbsData.count,
                                 s.bindMemory(to: UInt8.self).baseAddress, sig.count, &cert)
            }
        }
        defer { sayo_buf_free(&cert) }
        guard frc == 0, let cp = cert.data else { return nil }
        return Data(bytes: cp, count: cert.len)
    }

    static var exists: Bool {
        FileManager.default.fileExists(atPath: caFile.path) && FileManager.default.fileExists(atPath: leafFile.path) &&
            key(tag: caTag) != nil && key(tag: leafTag) != nil
    }

    static func ensure() throws {
        if exists, let leaf = try? Data(contentsOf: leafFile), let d = SayoCore.certDetails(leaf), d.notAfter > Date().addingTimeInterval(86400 * 7) {
            return
        }
        let caKey: SecKey
        if FileManager.default.fileExists(atPath: caFile.path) {
            guard let k = key(tag: caTag) else { throw SayoError(L("Local CA identity is missing")) }
            caKey = k
        } else {
            caKey = try key(tag: caTag) ?? makeKey(tag: caTag)
            guard let caPub = publicDER(caKey),
                  let caCert = buildCert(serial: UInt64(Date().timeIntervalSince1970), issuer: "SayoSign Local CA (\(UIDevice.current.name))",
                                         subject: "SayoSign Local CA (\(UIDevice.current.name))", days: 3650, pub: caPub, issuerPub: caPub,
                                         ca: true, dns: nil, ip: nil, signer: caKey) else {
                throw SayoError(L("Cannot create local certificate authority"))
            }
            try caCert.write(to: caFile)
        }
        let caCert = try Data(contentsOf: caFile)
        guard let caPub = publicDER(caKey) else { throw SayoError(L("Cannot read CA key")) }
        let issuerName = SayoCore.certDetails(caCert)?.subject ?? "SayoSign Local CA"
        let leafKey = try makeKey(tag: leafTag)
        guard let leafPub = publicDER(leafKey),
              let leaf = buildCert(serial: UInt64(Date().timeIntervalSince1970) + 1, issuer: issuerName, subject: "localhost", days: 365,
                                   pub: leafPub, issuerPub: caPub, ca: false, dns: "localhost", ip: "127.0.0.1", signer: caKey) else {
            throw SayoError(L("Cannot create localhost certificate"))
        }
        try leaf.write(to: leafFile)
        SecItemDelete([kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: leafLabel] as CFDictionary)
        guard let sc = SecCertificateCreateWithData(nil, leaf as CFData) else { throw SayoError(L("Invalid certificate")) }
        let st = SecItemAdd([kSecClass as String: kSecClassCertificate, kSecValueRef as String: sc,
                             kSecAttrLabel as String: leafLabel] as CFDictionary, nil)
        if st != errSecSuccess && st != errSecDuplicateItem { throw SayoError("Keychain error \(st)") }
    }

    static func identity() -> SecIdentity? {
        guard let leaf = try? Data(contentsOf: leafFile) else { return nil }
        let q: [String: Any] = [kSecClass as String: kSecClassIdentity,
                                kSecReturnRef as String: true,
                                kSecMatchLimit as String: kSecMatchLimitAll]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let arr = out as? [Any] else { return nil }
        for item in arr {
            let ident = item as! SecIdentity
            var c: SecCertificate?
            SecIdentityCopyCertificate(ident, &c)
            if let c = c, SecCertificateCopyData(c) as Data == leaf { return ident }
        }
        return nil
    }

    static func mobileconfig() -> Data? {
        guard let ca = try? Data(contentsOf: caFile) else { return nil }
        let inner: [String: Any] = ["PayloadType": "com.apple.security.root",
                                    "PayloadVersion": 1,
                                    "PayloadIdentifier": "dev.murk.sayosign.localca.cert",
                                    "PayloadUUID": UUID().uuidString,
                                    "PayloadDisplayName": "SayoSign Local CA",
                                    "PayloadDescription": "Lets SayoSign install apps from this iPhone. The private key never leaves the device.",
                                    "PayloadCertificateFileName": "SayoSignLocalCA.cer",
                                    "PayloadContent": ca]
        let outer: [String: Any] = ["PayloadType": "Configuration",
                                    "PayloadVersion": 1,
                                    "PayloadIdentifier": "dev.murk.sayosign.localca",
                                    "PayloadUUID": UUID().uuidString,
                                    "PayloadDisplayName": "SayoSign Local Installer",
                                    "PayloadOrganization": "SayoSign",
                                    "PayloadDescription": "Trust for the on-device install server of SayoSign.",
                                    "PayloadRemovalDisallowed": false,
                                    "PayloadContent": [inner]]
        return try? PropertyListSerialization.data(fromPropertyList: outer, format: .xml, options: 0)
    }

    static func reset() {
        SecItemDelete([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: caTag] as CFDictionary)
        SecItemDelete([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: leafTag] as CFDictionary)
        SecItemDelete([kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: leafLabel] as CFDictionary)
        try? FileManager.default.removeItem(at: caFile)
        try? FileManager.default.removeItem(at: leafFile)
    }
}

struct Served {
    var ipa: URL
    var bundleID: String
    var version: String
    var title: String
    var icon: Data?
    var token: String
    var trace: InstallTrace = .server
    var openTime: TimeInterval?
    var isSelfUpdate: Bool {
        guard let own = Bundle.main.bundleIdentifier, !own.isEmpty else { return false }
        return bundleID.caseInsensitiveCompare(own) == .orderedSame
    }
    var coverage = InstallCoverage()
    var completed = false
    var keepAliveReleased = false
    var cleanupID: UUID?
    var signedAppID: UUID?
}

// Listener and background lifecycle run on main. Sessions and connections belong to queue.
final class InstallServer: @unchecked Sendable {
    static let shared = InstallServer()
    @MainActor private let tls = InstallListener()
    @MainActor private let plain = InstallListener()
    @MainActor private var preparing = false
    private let queue = DispatchQueue(label: "dev.murk.sayosign.server")
    private var sessions: [String: Served] = [:]
    private struct Transfer {
        let token: String
    }
    private var transfers: [ObjectIdentifier: Transfer] = [:]
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var activity: [ObjectIdentifier: DispatchTime] = [:]
    private var diagnostics: [ObjectIdentifier: InstallConnectionLog] = [:]
    private var firstRequests: [String: Set<String>] = [:]
    private var port: UInt16 = 47616
    private var player: AVAudioPlayer?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var owners = Set<String>()
    @MainActor func holdsKeepAlive(_ owner: String) -> Bool { owners.contains(owner) }
    private var backgroundGeneration = UUID()

    @MainActor var httpsBase: String { queue.sync { "https://localhost:\(port)" } }
    @MainActor var httpBase: String { queue.sync { "http://127.0.0.1:\(port + 1)" } }

    @MainActor
    func start(port requested: Int, secure: Bool = true, verifyTrust: Bool = false, restart: Bool = false, trace: InstallTrace = .server) async throws {
        guard (1...65534).contains(requested) else { throw URLError(.badURL) }
        guard !preparing else { throw URLError(.resourceUnavailable) }
        preparing = true
        defer { preparing = false }
        let p = UInt16(requested)
        if queue.sync(execute: { port != p }) {
            guard queue.sync(execute: { sessions.isEmpty }) else { throw URLError(.resourceUnavailable) }
            plain.stop()
            tls.stop()
            queue.sync { port = p }
        }
        if restart { plain.stop() }
        let accept: (NWConnection) -> Void = { c in self.queue.async { self.accept(c) } }
        let base = httpBase
        try await plain.prepare(port: p + 1, parameters: { .tcp }, log: { trace.note($0) }, accept: accept) {
            (try? await Installer.ping(base, trace: trace)) == true
        }
        if secure {
            try await tls.prepare(port: p, parameters: {
                try LocalCA.ensure()
                guard let ident = LocalCA.identity(), let secIdent = sec_identity_create(ident) else {
                    throw SayoError(L("Local CA identity is missing"))
                }
                let options = NWProtocolTLS.Options()
                sec_protocol_options_set_local_identity(options.securityProtocolOptions, secIdent)
                sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
                return NWParameters(tls: options, tcp: NWProtocolTCP.Options())
            }, log: { trace.note($0) }, accept: accept) {
                guard verifyTrust else { return true }
                do { return try await Installer.ping(self.httpsBase, trace: trace) }
                catch let error as URLError where [.serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
                                                   .serverCertificateHasBadDate, .serverCertificateNotYetValid].contains(error.code) {
                    trace.note("HTTPS certificate trust failed: \(error.code.rawValue)")
                    throw InstallNeedsSetup()
                } catch {
                    return false
                }
            }
        }
        guard case .ready = plain.listener?.state else { throw URLError(.cannotConnectToHost) }
    }

    @MainActor
    func resetCA() throws {
        guard !preparing, queue.sync(execute: { sessions.isEmpty }) else { throw URLError(.resourceUnavailable) }
        tls.stop()
        LocalCA.reset()
    }

    func isServing(_ ipa: URL) -> Bool {
        queue.sync { sessions.values.contains { $0.ipa.standardizedFileURL == ipa.standardizedFileURL } }
    }

    func serve(_ s: Served) {
        queue.sync {
            let superseded = sessions.values.filter { $0.ipa == s.ipa }.map(\.token)
            sessions[s.token] = s
            s.trace.note(s.isSelfUpdate ? "Self-update registered · keep-alive requested" : "Session registered · keep-alive requested")
            keepAlive(true, owner: s.token)
            for token in superseded { removeSession(token) }
            expire(s.token, after: 600)
        }
    }

    func recordOpenTime(_ time: TimeInterval, token: String) {
        queue.async { self.sessions[token]?.openTime = time }
    }

    func withdraw(_ token: String) { queue.async { self.removeSession(token) } }

    private func removeSession(_ token: String) {
        guard !transfers.values.contains(where: { $0.token == token }),
              let session = sessions.removeValue(forKey: token) else { return }
        firstRequests[token] = nil
        session.trace.note("Session released")
        if !session.keepAliveReleased { keepAlive(false, owner: token, trace: session.trace) }
    }

    private func expire(_ token: String, after seconds: Int) {
        guard let session = sessions[token] else { return }
        // Do not let a timer from a previous request expire a resumed download.
        let id = UUID()
        sessions[token]?.cleanupID = id
        session.trace.note("Cleanup scheduled in \(seconds) s")
        queue.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self] in
            guard let self, self.sessions[token]?.cleanupID == id else { return }
            self.removeSession(token)
        }
    }

    private func transferClosed(_ transfer: Transfer) {
        let token = transfer.token
        guard let session = sessions[token] else { return }
        guard !transfers.values.contains(where: { $0.token == token }) else { return }
        if session.isSelfUpdate {
            if session.completed {
                // Keep the URL valid for retries without holding the app awake for its own replacement.
                sessions[token]?.keepAliveReleased = true
                session.trace.note("Self-update IPA sent · releasing keep-alive")
                keepAlive(false, owner: token, trace: session.trace)
            } else {
                session.trace.note("Self-update transfer incomplete · retaining keep-alive for retry")
            }
        }
        expire(token, after: session.completed ? 20 : 120)
    }

    private func accept(_ c: NWConnection) {
        let id = ObjectIdentifier(c)
        let log = InstallConnectionLog()
        diagnostics[id] = log
        connections[id] = c
        activity[id] = .now()
        watch(c)
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c, self.connections[id] === c else { return }
            log.note("Connection \(state)", since: log.opened)
            switch state {
            case .failed, .cancelled:
                if case .failed(let error) = state { log.reason = "failed: \(error)" }
                log.note("Closed · \(log.reason)", since: log.opened)
                self.diagnostics[id] = nil
                self.connections[id] = nil
                self.activity[id] = nil
                if let transfer = self.transfers.removeValue(forKey: id) {
                    self.transferClosed(transfer)
                }
                c.cancel()
            default: break
            }
        }
        c.start(queue: queue)
        receive(c, buffer: Data())
    }

    private func watch(_ c: NWConnection) {
        queue.asyncAfter(deadline: .now() + 30) { [weak c] in
            guard let c, let last = self.activity[ObjectIdentifier(c)] else { return }
            if last + 30 <= .now() {
                self.diagnostics[ObjectIdentifier(c)]?.reason = "idle timeout"
                c.cancel()
            } else { self.watch(c) }
        }
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self, self.connections[ObjectIdentifier(c)] === c else { return }
            self.activity[ObjectIdentifier(c)] = .now()
            var buf = buffer
            if let d = data { buf.append(d) }
            if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<r.lowerBound], as: UTF8.self)
                let body = buf[r.upperBound...]
                let length = head.components(separatedBy: "\r\n")
                    .first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? "") } ?? 0
                if body.count >= min(length, 1 << 20) || done || err != nil {
                    self.handle(c, head: head, body: Data(body))
                    return
                }
            }
            if done || err != nil || buf.count > (1 << 20) + 65536 {
                self.diagnostics[ObjectIdentifier(c)]?.reason = err.map { "receive: \($0)" } ?? (done ? "peer EOF" : "request limit")
                c.cancel(); return
            }
            self.receive(c, buffer: buf)
        }
    }

    private func respond(_ c: NWConnection, status: String, type: String, body: Data, close: Bool = true) {
        var h = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        if type.contains("mobileconfig") { h = h.replacingOccurrences(of: "\r\n\r\n", with: "\r\nContent-Disposition: attachment; filename=\"SayoSign.mobileconfig\"\r\n\r\n") }
        var out = Data(h.utf8)
        out.append(body)
        let log = diagnostics[ObjectIdentifier(c)]
        c.send(content: out, completion: .contentProcessed { error in
            log?.response(status, error: error)
            if close { c.cancel() }
        })
    }

    private func handle(_ c: NWConnection, head: String, body: Data = Data()) {
        let first = head.components(separatedBy: "\r\n").first ?? ""
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else {
            diagnostics[ObjectIdentifier(c)]?.reason = "malformed request"
            c.cancel(); return
        }
        let method = String(parts[0])
        let token = URLComponents(string: String(parts[1]))?.queryItems?.first { $0.name == "t" }?.value
        let served = token.flatMap { sessions[$0] }
        let httpBase = "http://127.0.0.1:\(port + 1)"
        var path = String(parts[1])
        if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
        let log = diagnostics[ObjectIdentifier(c)]
        log?.request = ProcessInfo.processInfo.systemUptime
        let verb = ["GET", "HEAD", "POST"].contains(method) ? method : "OTHER"
        log?.method = verb
        if path == "/ping" {
            log?.note("Internal /ping")
        } else if ["/manifest.plist", "/icon.png", "/app.ipa"].contains(path) {
            if let served {
                log?.trace = served.trace
                let first = path == "/app.ipa" && firstRequests[served.token, default: []].insert(verb).inserted
                let source = served.trace === InstallTrace.server ? "Self-test" : "iOS"
                log?.note("\(source) \(first ? "first " : "")\(verb) \(path)", since: first ? served.openTime : nil)
            } else {
                log?.note("\(verb) \(path) · missing or expired session")
            }
        } else { log?.note("Local \(verb)") }
        switch path {
        case "/udid.mobileconfig":
            respond(c, status: "200 OK", type: "application/x-apple-aspen-config", body: InstallServer.udidProfile(base: httpBase))
        case "/udid/receive":
            // iOS posts a signed plist with the device attributes (Profile Service).
            let text = String(decoding: body, as: UTF8.self)
            var udid: String?
            if let block = text.range(of: "<key>UDID</key>\\s*<string>[0-9A-Fa-f-]{20,50}</string>", options: .regularExpression) {
                let piece = String(text[block])
                if let v = piece.range(of: "[0-9A-Fa-f-]{20,50}(?=</string>)", options: .regularExpression) { udid = String(piece[v]) }
            }
            if let u = udid {
                log?.note("UDID received")
                let to = "\(httpBase)/udid/done?u=\(u)"
                let h = "HTTP/1.1 301 Moved Permanently\r\nLocation: \(to)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                c.send(content: Data(h.utf8), completion: .contentProcessed { error in log?.response("301", error: error); c.cancel() })
                DispatchQueue.main.async { AppState.shared.handleOpen(URL(string: "sayosign://udid?value=\(u)")!) }
            } else {
                log?.note("UDID: no UDID in the profile reply")
                respond(c, status: "400 Bad Request", type: "text/plain", body: Data("no UDID".utf8))
            }
        case "/udid/done":
            let q = head.components(separatedBy: "\r\n").first ?? ""
            let u = q.range(of: "[0-9A-Fa-f-]{20,50}", options: .regularExpression).map { String(q[$0]) } ?? ""
            let html = "<!doctype html><meta name=viewport content='width=device-width,initial-scale=1'><body style='font:17px -apple-system;text-align:center;padding:40px 20px;background:#111;color:#eee'><h2>UDID</h2><p style='word-break:break-all;font-family:monospace'>\(u)</p><p><a style='display:inline-block;padding:14px 28px;border-radius:14px;background:#e8506a;color:#fff;text-decoration:none' href='sayosign://udid?value=\(u)'>Open SayoSign</a></p><script>location.href='sayosign://udid?value=\(u)'</script>"
            respond(c, status: "200 OK", type: "text/html; charset=utf-8", body: Data(html.utf8))
        case "/ping":
            respond(c, status: "200 OK", type: "text/plain", body: Data("ok".utf8))
        case "/ca.mobileconfig":
            if let d = LocalCA.mobileconfig() {
                respond(c, status: "200 OK", type: "application/x-apple-aspen-config", body: d)
            } else {
                respond(c, status: "404 Not Found", type: "text/plain", body: Data())
            }
        case "/manifest.plist":
            guard let s = served else { respond(c, status: "404 Not Found", type: "text/plain", body: Data()); return }
            respond(c, status: "200 OK", type: "text/xml", body: manifest(s))
        case "/icon.png":
            guard let served else { respond(c, status: "404 Not Found", type: "text/plain", body: Data()); return }
            if let d = served.icon { respond(c, status: "200 OK", type: "image/png", body: d) }
            else if let d = UIImage(named: "Logo")?.pngData() { respond(c, status: "200 OK", type: "image/png", body: d) }
            else { respond(c, status: "404 Not Found", type: "text/plain", body: Data()) }
        case "/app.ipa":
            guard let s = served else { respond(c, status: "404 Not Found", type: "text/plain", body: Data()); return }
            guard method == "GET" || method == "HEAD" else {
                respond(c, status: "405 Method Not Allowed", type: "text/plain", body: Data()); return
            }
            let fields = head.components(separatedBy: "\r\n").dropFirst()
            let ranges = fields.filter { $0.lowercased().hasPrefix("range:") }
            // No validators are advertised, so If-Range must fetch a fresh copy.
            let canResume = method == "GET" && ranges.count == 1 && !fields.contains { $0.lowercased().hasPrefix("if-range:") }
            let range = canResume ? ranges.first.map { String($0.dropFirst(6)) } : nil
            streamFile(c, session: s, head: method == "HEAD", range: range)
        default:
            respond(c, status: "404 Not Found", type: "text/plain", body: Data())
        }
    }

    private func manifest(_ s: Served) -> Data {
        let httpsBase = "https://localhost:\(port)"
        let dict: [String: Any] = ["items": [[
            "assets": [["kind": "software-package", "url": "\(httpsBase)/app.ipa?t=\(s.token)"],
                       ["kind": "display-image", "url": "\(httpsBase)/icon.png?t=\(s.token)"],
                       ["kind": "full-size-image", "url": "\(httpsBase)/icon.png?t=\(s.token)"]],
            "metadata": ["bundle-identifier": s.bundleID, "bundle-version": s.version, "kind": "software", "title": s.title]
        ]]]
        return (try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)) ?? Data()
    }

    private func streamFile(_ c: NWConnection, session: Served, head: Bool, range: String?) {
        let log = diagnostics[ObjectIdentifier(c)]
        let url = session.ipa
        let h: FileHandle
        do { h = try FileHandle(forReadingFrom: url) } catch {
            log?.note("IPA open failed: \(InstallTrace.error(error))")
            respond(c, status: "404 Not Found", type: "text/plain", body: Data())
            return
        }
        let payload: InstallPayload
        do {
            let end = try h.seekToEnd()
            guard let total = Int64(exactly: end), total > 0 else { throw URLError(.cannotOpenFile) }
            payload = InstallPayload(size: total, range: range)
            try h.seek(toOffset: UInt64(payload.bytes.lowerBound))
        } catch {
            try? h.close()
            log?.note("IPA seek failed: \(InstallTrace.error(error))")
            respond(c, status: "500 Internal Server Error", type: "text/plain", body: Data()); return
        }
        let size = payload.length
        var bytesSent: Int64 = 0
        var nextProgress = 10
        if head || payload.status == 416 {
            try? h.close()
            c.send(content: payload.header, completion: .contentProcessed { error in
                log?.response("\(payload.status) headers", error: error)
                c.cancel()
            })
            return
        }
        if session.keepAliveReleased {
            sessions[session.token]?.keepAliveReleased = false
            session.trace.note("Self-update GET retry · keep-alive requested")
            keepAlive(true, owner: session.token)
        }
        if !transfers.values.contains(where: { $0.token == session.token }) {
            sessions[session.token]?.completed = false
        }
        transfers[ObjectIdentifier(c)] = Transfer(token: session.token)
        func pump() {
            guard self.connections[ObjectIdentifier(c)] === c else { try? h.close(); return }
            let chunk: Data
            let remaining = min(1 << 18, size - bytesSent)
            do { chunk = remaining == 0 ? Data() : try h.read(upToCount: Int(remaining)) ?? Data() }
            catch {
                log?.reason = "IPA read failed: \(InstallTrace.error(error))"
                log?.progress(bytesSent, size: size, stage: "read failed")
                try? h.close(); c.cancel(); return
            }
            if chunk.isEmpty {
                try? h.close()
                c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
                    if error == nil, bytesSent == size, self.transfers[ObjectIdentifier(c)] != nil,
                       self.sessions[session.token]?.coverage.record(payload) == true {
                        self.sessions[session.token]?.completed = true
                        if let id = session.signedAppID {
                            Task { @MainActor in AppState.shared.markInstallTransferComplete(id) }
                        }
                    }
                    let label = payload.length == payload.size ? "IPA sent" : "range sent"
                    log?.reason = error.map { "final send: \($0)" } ?? (bytesSent == size ? label : "short read")
                    log?.progress(bytesSent, size: size, stage: log?.reason ?? "EOF")
                    c.cancel()
                })
                return
            }
            let firstSend = bytesSent == 0 ? ProcessInfo.processInfo.systemUptime : nil
            c.send(content: chunk, completion: .contentProcessed { err in
                if let err = err {
                    log?.reason = "IPA send failed: \(err)"
                    log?.progress(bytesSent, size: size, stage: "interrupted")
                    try? h.close(); c.cancel(); return
                }
                self.activity[ObjectIdentifier(c)] = .now()
                if let firstSend, let log {
                    let latency = (ProcessInfo.processInfo.systemUptime - log.request) * 1000
                    log.note(String(format: "First IPA chunk sent · request to first chunk %.1f ms", latency), since: firstSend)
                }
                bytesSent += Int64(chunk.count)
                if size > 0, bytesSent >= size / 10 * Int64(nextProgress), bytesSent < size {
                    log?.progress(bytesSent, size: size, stage: "progress")
                    nextProgress = (Int(Double(bytesSent) / Double(size) * 10) + 1) * 10
                }
                pump()
            })
        }
        c.send(content: payload.header, completion: .contentProcessed { error in
            log?.response("\(payload.status) headers", error: error)
            if error != nil { try? h.close(); c.cancel(); return }
            log?.reason = "IPA transfer interrupted"
            pump()
        })
    }

    func keepAlive(_ on: Bool, owner: String, trace: InstallTrace? = nil) {
        DispatchQueue.main.async {
            if on {
                self.owners.insert(owner)
                if self.bgTask == .invalid {
                    let generation = UUID()
                    self.backgroundGeneration = generation
                    self.bgTask = UIApplication.shared.beginBackgroundTask(withName: "install") { [weak self] in
                        guard let self, self.backgroundGeneration == generation, self.bgTask != .invalid else { return }
                        UIApplication.shared.endBackgroundTask(self.bgTask)
                        self.bgTask = .invalid
                    }
                }
                guard AppState.shared.settings.keepAliveAudio, self.player == nil else { return }
                try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
                try? AVAudioSession.sharedInstance().setActive(true)
                let p = try? AVAudioPlayer(data: InstallServer.silentWAV())
                p?.numberOfLoops = -1
                p?.volume = 0
                p?.play()
                self.player = p
            } else {
                guard self.owners.remove(owner) != nil else { return }
                guard self.owners.isEmpty else {
                    trace?.note("Keep-alive released · shared by \(self.owners.count) other task(s)")
                    return
                }
                self.player?.stop()
                self.player = nil
                try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
                if self.bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.bgTask)
                    self.bgTask = .invalid
                }
                trace?.note("Keep-alive released · no remaining owners")
            }
        }
    }

    /// Profile Service request: iOS sends this iPhone's UDID to SayoSign's own server.
    static func udidProfile(base: String) -> Data {
        let content: [String: Any] = ["URL": "\(base)/udid/receive", "DeviceAttributes": ["UDID", "PRODUCT"]]
        let p: [String: Any] = ["PayloadContent": content, "PayloadOrganization": "SayoSign",
                                "PayloadDisplayName": "SayoSign UDID",
                                "PayloadDescription": "Sends this iPhone's UDID to the SayoSign app on this iPhone. Nothing is installed.",
                                "PayloadIdentifier": "dev.murk.sayosign.udid", "PayloadUUID": UUID().uuidString,
                                "PayloadType": "Profile Service", "PayloadVersion": 1]
        return (try? PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0)) ?? Data()
    }

    static func silentWAV() -> Data {
        let rate: UInt32 = 8000
        let samples: UInt32 = rate
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(Data("RIFF".utf8)); u32(36 + samples * 2); d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(samples * 2)
        d.append(Data(count: Int(samples) * 2))
        return d
    }
}

enum Installer {
    @MainActor private static var pending = Set<String>()
    static func trusted(port: Int) async -> Bool {
        (try? await ping("https://localhost:\(port)")) == true
    }

    static func ping(_ base: String, trace: InstallTrace = .server) async throws -> Bool {
        let name = base.hasPrefix("https:") ? "HTTPS" : "HTTP"
        let started = ProcessInfo.processInfo.systemUptime
        trace.note("Internal \(name) /ping start")
        guard let u = URL(string: "\(base)/ping") else { return false }
        var r = URLRequest(url: u)
        r.timeoutInterval = 4
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 4
        let s = URLSession(configuration: config)
        defer { s.invalidateAndCancel() }
        do {
            let (d, resp) = try await s.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let ok = code == 200 && String(decoding: d, as: UTF8.self) == "ok"
            trace.note("Internal \(name) /ping \(code) \(ok ? "OK" : "failed")", since: started)
            return ok
        } catch {
            trace.note("Internal \(name) /ping failed: \(InstallTrace.error(error))", since: started)
            throw error
        }
    }

    /// The manifest service base URL, or nil when installs go through the local HTTPS server.
    @MainActor
    static func manifestService(_ state: AppState) -> URL? {
        var s = state.settings.manifestService.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let u = URL(string: s), u.scheme == "https", let host = u.host, !host.isEmpty,
              u.query == nil, u.fragment == nil else { return nil }
        return u
    }

    /// Whether this app goes through the pairing tunnel instead of an over-the-air install.
    @MainActor
    static func usesPairing(_ app: SignedApp, state: AppState) -> Bool {
        switch state.settings.installMethod {
        case 1: return false
        case 2: return true
        default: return (app.viaAppleID == true || app.requiresPairing == true) && DeviceLink.isPaired
        }
    }

    /// Installs the app. Returns true when it is already installed (pairing tunnel), false when
    /// iOS now shows its own install prompt (over the air).
    @MainActor
    @discardableResult
    static func install(_ app: SignedApp, state: AppState) async throws -> Bool {
        let pairing = usesPairing(app, state: state)
        let ipa = state.ipaURL(app)
        guard let file = try? ipa.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              file.isRegularFile == true, let length = file.fileSize, length > 0,
              (app.size <= 0 || Int64(length) == app.size), FileManager.default.isReadableFile(atPath: ipa.path),
              InstallCompatibility.validIdentifier(app.bundleID) else { throw SayoError(L("This file is not a valid IPA")) }
        if let expiry = app.validUntil, expiry <= Date() { throw SayoError(L("The certificate or provisioning profile has expired.")) }
        if let minimum = app.minimumOS, !InstallCompatibility.supports(minimum) { throw SayoError(LF("Requires iOS %@ or later.", minimum)) }
        if app.allowsDirectInstall == false { throw SayoError(L("This profile does not allow direct installation.")) }
        if app.requiresPairing == true && !pairing { throw SayoError(L("This profile requires pairing. Check Installation settings.")) }
        // Allow genuine OTA self-updates, but do not replace this app just
        // because a different app was assigned the active profile's fixed ID.
        let source = app.libraryID.flatMap { id in state.library.first { $0.id == id } }
        if let own = Bundle.main.bundleIdentifier, own.caseInsensitiveCompare(app.bundleID) == .orderedSame,
           pairing || InstallCompatibility.wouldReplaceHost(source: source?.bundleID, target: app.bundleID) {
            throw SayoError(LF("This app got SayoSign's own bundle ID (%@), so installing it would replace SayoSign and iOS refuses. Sign SayoSign with another certificate, or use an Apple ID or a wildcard certificate for this app.", own))
        }
        guard state.installing.insert(app.id).inserted else { throw URLError(.resourceUnavailable) }
        defer { state.installing.remove(app.id) }
        if pairing {
            state.busy = L("Connecting to this iPhone")
            defer { state.busy = nil }
            try await DeviceLink.install(ipa: state.ipaURL(app), address: state.settings.tunnelAddress, port: 49152) { pct, stage in
                switch stage {
                case "tunnel": state.busy = L("Connecting to this iPhone")
                case "upload": state.busy = L("Uploading")
                case "install": state.busy = LF("Installing %d%%", pct)
                default: break
                }
            }
            state.markInstallTransferComplete(app.id)
            return true
        }
        let server = InstallServer.shared
        let service = manifestService(state)
        if service == nil && !state.settings.manifestService.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw URLError(.badURL)
        }
        guard pending.insert(app.bundleID).inserted else { throw URLError(.resourceUnavailable) }
        defer { pending.remove(app.bundleID) }
        let trace = InstallTrace()
        trace.note("OTA start")
        let token = UUID().uuidString
        var iconData: Data?
        if let source, let img = state.icon(for: source) {
            iconData = img.pngData()
        }
        let preparation = ProcessInfo.processInfo.systemUptime
        do {
            try await server.start(port: state.settings.serverPort, secure: service == nil, verifyTrust: true, trace: trace)
            try Task.checkCancellation()
            trace.note("Server prepared", since: preparation)
        } catch {
            trace.note("Server preparation failed: \(InstallTrace.error(error))", since: preparation)
            throw error
        }
        let served = Served(ipa: ipa, bundleID: app.bundleID, version: app.manifestVersion, title: app.name,
                            icon: iconData, token: token, trace: trace, signedAppID: app.id)
        server.serve(served)
        var manifest = "\(server.httpsBase)/manifest.plist?t=\(token)"
        if let base = service {
            // The IPA comes straight from this iPhone over plain HTTP; the service only
            // turns these parameters into the manifest iOS asks for.
            let strict = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            func q(_ v: String) -> String { v.addingPercentEncoding(withAllowedCharacters: strict) ?? "" }
            let params = [("url", "\(server.httpBase)/app.ipa?t=\(token)"), ("id", app.bundleID),
                          ("v", served.version), ("name", app.name)]
            let query = params.map { "\($0.0)=\(q($0.1))" }.joined(separator: "&")
            var b = base.absoluteString
            while b.hasSuffix("/") { b.removeLast() }
            manifest = b + "/?" + query
        }
        trace.note("Manifest \(service == nil ? "local" : "remote") · IPA ready (\(length) B)")
        let enc = manifest.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?"))) ?? manifest
        guard let u = URL(string: "itms-services://?action=download-manifest&url=\(enc)") else { trace.note("Invalid itms-services URL"); server.withdraw(token); throw URLError(.badURL) }
        let openedAt = ProcessInfo.processInfo.systemUptime
        server.recordOpenTime(openedAt, token: token)
        trace.note("itms-services open")
        let opened = await UIApplication.shared.open(u)
        trace.note("itms-services open returned \(opened)", since: openedAt)
        guard opened else { server.withdraw(token); throw URLError(.unsupportedURL) }
        if served.isSelfUpdate {
            // Yield the foreground so iOS can replace this app. Do not exit:
            // the local server must stay alive until the IPA transfer completes.
            // This sideloaded app intentionally uses the private suspend selector.
            let application = UIApplication.shared
            let suspend = NSSelectorFromString("suspend")
            if application.applicationState == .background {
                trace.note("Self-update · already in background")
            } else if application.responds(to: suspend) {
                trace.note("Self-update · requesting Home Screen via suspend")
                _ = application.perform(suspend)
            } else {
                trace.note("Self-update · suspend unavailable; return to Home Screen manually")
            }
        }
        return false
    }

    static func openTrollStore(_ ipa: URL) -> Bool {
        guard let u = URL(string: "apple-magnifier://install?url=" + (ipa.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")),
              UIApplication.shared.canOpenURL(u) else { return false }
        UIApplication.shared.open(u)
        return true
    }
}

struct InstallNeedsSetup: LocalizedError {
    var errorDescription: String? { L("The local installer needs a one-time setup") }
}
