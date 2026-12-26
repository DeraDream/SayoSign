import Foundation
import Network

/// Separate from InstallServer: LAN uploads must never expose installer tokens,
/// certificates, pairing records, or arbitrary paths from the app sandbox.
final class WirelessTransferServer: @unchecked Sendable {
    struct SharedFile: Sendable {
        let id: UUID
        let name: String
        let size: Int64
        let url: URL
    }
    struct CatalogApp: Codable, Sendable {
        let name: String
        let bundleID: String
        let version: String
    }
    enum Event: Sendable {
        case ready(UInt16)
        case failed(String)
        case record(WirelessTransferRecord)
        case uploaded(UUID, URL)
    }

    private final class Peer {
        let connection: NWConnection
        var buffer = Data()
        var request: WirelessRequest?
        var count: Int64 = 0
        var file: URL?
        var handle: FileHandle?
        var transfer: UUID?
        var responding = false
        var failure: String?
        var activity = Date()
        var lastProgress = Date.distantPast
        init(_ connection: NWConnection) { self.connection = connection }
    }

    private let queue = DispatchQueue(label: "dev.murk.sayosign.wireless")
    private let event: @Sendable (Event) -> Void
    private let page: Data
    private let code: String
    private let address: String
    private var sharedFiles: [UUID: SharedFile]
    private var importedApps: [CatalogApp]
    private var authority = ""
    private var listener: NWListener?
    private var timer: DispatchSourceTimer?
    private var peers: [ObjectIdentifier: Peer] = [:]
    private var records: [UUID: WirelessTransferRecord] = [:]
    private var order: [UUID] = []
    private var access = WirelessAccess()

    init(address: String, code: String, page: Data, sharedFiles: [SharedFile] = [], importedApps: [CatalogApp] = [], event: @escaping @Sendable (Event) -> Void) {
        self.address = address
        self.code = code
        self.page = page
        self.sharedFiles = sharedFiles.reduce(into: [:]) { $0[$1.id] = $1 }
        self.importedApps = importedApps
        self.event = event
    }

    func start() { queue.async { self.listen() } }
    func stop() { queue.async { self.shutdown() } }
    func updateCatalog(sharedFiles: [SharedFile], importedApps: [CatalogApp]) {
        queue.async {
            self.sharedFiles = sharedFiles.reduce(into: [:]) { $0[$1.id] = $1 }
            self.importedApps = importedApps
        }
    }

    func finishImport(_ id: UUID, error: String?) {
        queue.async {
            guard var record = self.records[id] else { return }
            record.stage = error == nil ? .imported : .failed
            record.error = error
            self.publish(record)
        }
    }

    private func listen() {
        do {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .wifi
            parameters.includePeerToPeer = false
            // Bind to this Wi-Fi IPv4 address, not every interface (VPN/cellular/etc.).
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: .any)
            let current = try NWListener(using: parameters, on: .any)
            listener = current
            current.stateUpdateHandler = { [weak self, weak current] state in
                guard let self, let current, self.listener === current else { return }
                switch state {
                case .ready:
                    guard let port = current.port?.rawValue else { return }
                    self.authority = "\(self.address):\(port)"
                    self.event(.ready(port))
                case .failed(let error), .waiting(let error):
                    self.event(.failed(error.localizedDescription))
                    self.shutdown()
                default: break
                }
            }
            current.newConnectionHandler = { [weak self] connection in
                guard let self, self.listener != nil, self.peers.count < 8 else { connection.cancel(); return }
                let peer = Peer(connection)
                self.peers[ObjectIdentifier(connection)] = peer
                connection.stateUpdateHandler = { [weak self, weak peer] state in
                    guard let self, let peer else { return }
                    switch state {
                    case .failed, .cancelled: self.remove(peer, error: "Transfer interrupted.")
                    default: break
                    }
                }
                connection.start(queue: self.queue)
                self.receive(peer)
            }
            current.start(queue: queue)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 10, repeating: 10)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                for peer in Array(self.peers.values) where Date().timeIntervalSince(peer.activity) > 60 {
                    self.remove(peer, error: "Transfer timed out.")
                }
            }
            self.timer = timer
            timer.resume()
        } catch { event(.failed(error.localizedDescription)); shutdown() }
    }

    private func shutdown() {
        listener?.cancel()
        listener = nil
        timer?.cancel()
        timer = nil
        for peer in Array(peers.values) { remove(peer, error: "Transfer stopped.") }
        access = WirelessAccess()
    }

    private func receive(_ peer: Peer) {
        peer.connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak peer] data, _, done, error in
            guard let self, let peer, self.peers[ObjectIdentifier(peer.connection)] === peer, !peer.responding else { return }
            do {
                if let data, !data.isEmpty {
                    peer.activity = Date()
                    if peer.request == nil {
                        peer.buffer.append(data)
                        if let (request, body) = try WirelessRequest.parse(peer.buffer) {
                            peer.buffer.removeAll(keepingCapacity: false)
                            peer.request = request
                            try self.route(peer, request: request, initial: body)
                        }
                    } else { try self.consume(peer, data: data) }
                }
                guard !peer.responding else { return }
                if done || error != nil { self.remove(peer, error: "Transfer interrupted.") }
                else { self.receive(peer) }
            } catch let failure as WirelessRequest.Failure {
                self.reply(peer, status: failure.status, object: ["error": failure.message])
            } catch {
                self.reply(peer, status: 507, object: ["error": "Could not save the uploaded file."])
            }
        }
    }

    private func route(_ peer: Peer, request: WirelessRequest, initial: Data) throws {
        guard request.acceptsOrigin(authority: authority) else {
            throw WirelessRequest.Failure(status: 403, message: "Request origin is not allowed.")
        }
        guard Int64(initial.count) <= request.length else {
            throw WirelessRequest.Failure(status: 400, message: "Unexpected request body.")
        }
        if request.method == "GET", request.target == "/" {
            respond(peer, status: 200, type: "text/html; charset=utf-8", body: page)
            return
        }
        if request.method == "POST", request.target == "/api/auth" {
            guard request.length == 6 else { throw WirelessRequest.Failure(status: 400, message: "Enter the six-digit access code.") }
            try consume(peer, data: initial)
            return
        }
        guard access.permits(request.session) else {
            throw WirelessRequest.Failure(status: 401, message: "Enter the access code shown on your iPhone.")
        }
        if request.method == "GET", request.target == "/api/catalog" {
            let files: [[String: Any]] = sharedFiles.values.map { ["id": $0.id.uuidString, "name": $0.name, "size": $0.size] }
            let apps = try JSONSerialization.jsonObject(with: JSONEncoder().encode(importedApps))
            reply(peer, status: 200, object: ["signed": files, "imported": apps])
        } else if request.method == "GET", request.target.hasPrefix("/api/download/"),
                  let id = UUID(uuidString: String(request.target.dropFirst("/api/download/".count))), let file = sharedFiles[id] {
            try sendFile(peer, file: file)
        } else if request.method == "GET", request.target == "/api/transfers" {
            let data = try JSONEncoder().encode(order.compactMap { records[$0] })
            respond(peer, status: 200, type: "application/json", body: data)
        } else if request.method == "POST", request.target == "/api/upload" {
            guard !records.values.contains(where: \.active) else {
                throw WirelessRequest.Failure(status: 409, message: "Another file is being uploaded or imported. Try again shortly.")
            }
            guard request.length > 0, let name = WirelessRequest.filename(request.headers["x-filename"])
                    ?? WirelessRequest.pluginFilename(request.headers["x-filename"])
                    ?? WirelessRequest.frameworkArchiveFilename(request.headers["x-filename"]) else {
                throw WirelessRequest.Failure(status: 400, message: "Choose an IPA, DEB, DYLIB or framework ZIP file.")
            }
            if name.lowercased().hasSuffix(".framework.zip"), UInt64(request.length) > FrameworkArchiveValidator.sizeLimit {
                throw WirelessRequest.Failure(status: 413, message: "Framework archives are limited to 512 MiB.")
            }
            let free = (try FileManager.default.attributesOfFileSystem(forPath: NSTemporaryDirectory())[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
            guard free > request.length + 256 * 1024 * 1024 else {
                throw WirelessRequest.Failure(status: 507, message: "Not enough free space on the iPhone.")
            }
            let id = UUID()
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Wireless-\(id.uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent(name)
            peer.file = file
            guard FileManager.default.createFile(atPath: file.path, contents: nil,
                                                  attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
                throw WirelessRequest.Failure(status: 507, message: "Could not save the uploaded file.")
            }
            peer.handle = try FileHandle(forWritingTo: file)
            peer.transfer = id
            order.insert(id, at: 0)
            while order.count > 50 { if let old = order.popLast() { records[old] = nil } }
            publish(WirelessTransferRecord(id: id, name: name, total: request.length))
            try consume(peer, data: initial)
        } else { reply(peer, status: 404, object: ["error": "Not found."]) }
    }

    private func consume(_ peer: Peer, data: Data) throws {
        guard let request = peer.request, Int64(data.count) <= request.length - peer.count else {
            throw WirelessRequest.Failure(status: 400, message: "Unexpected request body.")
        }
        peer.count += Int64(data.count)
        if request.target == "/api/auth" {
            peer.buffer.append(data)
            if peer.count == request.length {
                let token = try access.authenticate(String(decoding: peer.buffer, as: UTF8.self), expected: code)
                reply(peer, status: 200, object: ["ok": true], headers: "Set-Cookie: sayo_transfer=\(token); HttpOnly; SameSite=Strict; Path=/; Max-Age=1800\r\n")
            }
            return
        }
        guard let handle = peer.handle, let id = peer.transfer, var record = records[id] else {
            throw WirelessRequest.Failure(status: 400, message: "Invalid upload.")
        }
        try handle.write(contentsOf: data)
        record.received = peer.count
        records[id] = record
        if peer.count == request.length {
            try handle.close()
            peer.handle = nil
            guard let file = peer.file else { throw WirelessRequest.Failure(status: 500, message: "Upload was lost.") }
            peer.file = nil // Ownership passes to the import task; disconnect/stop must not delete it.
            record.stage = .importing
            publish(record)
            event(.uploaded(id, file))
            reply(peer, status: 202, object: ["id": id.uuidString])
        } else if Date().timeIntervalSince(peer.lastProgress) > 0.2 {
            peer.lastProgress = Date()
            event(.record(record))
        }
    }

    private func publish(_ record: WirelessTransferRecord) {
        records[record.id] = record
        event(.record(record))
    }

    private func remove(_ peer: Peer, error: String) {
        guard peers.removeValue(forKey: ObjectIdentifier(peer.connection)) != nil else { return }
        try? peer.handle?.close()
        peer.handle = nil
        if let file = peer.file {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            peer.file = nil
        }
        if let id = peer.transfer, var record = records[id], record.stage == .uploading {
            record.stage = .failed
            record.error = error
            publish(record)
        }
        peer.connection.cancel()
    }

    private func sendFile(_ peer: Peer, file: SharedFile) throws {
        let root = Paths.signed.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let resolved = file.url.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolved.hasPrefix(root) else { throw WirelessRequest.Failure(status: 403, message: "File is outside the shared directory.") }
        let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? NSNumber)?.int64Value == file.size else {
            throw WirelessRequest.Failure(status: 404, message: "File is no longer available. Restart wireless transfer.")
        }
        peer.handle = try FileHandle(forReadingFrom: file.url)
        peer.responding = true
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(file.size)\r\nContent-Disposition: attachment; filename=\"SayoSign.ipa\"\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n\r\n"
        peer.connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self, weak peer] error in
            guard let self, let peer else { return }
            if error != nil { self.remove(peer, error: "Transfer interrupted.") }
            else { self.sendChunk(peer, remaining: file.size) }
        })
    }

    private func sendChunk(_ peer: Peer, remaining: Int64) {
        guard peers[ObjectIdentifier(peer.connection)] === peer else { return }
        guard remaining > 0, let handle = peer.handle else { remove(peer, error: "Transfer finished."); return }
        do {
            guard let data = try handle.read(upToCount: Int(min(65536, remaining))), !data.isEmpty else {
                remove(peer, error: "File changed during transfer."); return
            }
            peer.activity = Date()
            peer.connection.send(content: data, completion: .contentProcessed { [weak self, weak peer] error in
                guard let self, let peer else { return }
                if error != nil { self.remove(peer, error: "Transfer interrupted.") }
                else { self.sendChunk(peer, remaining: remaining - Int64(data.count)) }
            })
        } catch { remove(peer, error: "File could not be read.") }
    }

    private func reply(_ peer: Peer, status: Int, object: [String: Any], headers: String = "") {
        peer.failure = object["error"] as? String
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        respond(peer, status: status, type: "application/json", body: body, headers: headers)
    }

    private func respond(_ peer: Peer, status: Int, type: String, body: Data, headers: String = "") {
        guard !peer.responding else { return }
        peer.responding = true
        let reason = [200: "OK", 202: "Accepted", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 409: "Conflict", 411: "Length Required", 413: "Content Too Large", 429: "Too Many Requests", 431: "Request Header Fields Too Large", 500: "Internal Server Error", 507: "Insufficient Storage"][status] ?? "Error"
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'\r\n\(headers)\r\n"
        peer.connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { [weak self, weak peer] _ in
            guard let self, let peer else { return }
            self.remove(peer, error: peer.failure ?? "Transfer interrupted.")
        })
    }
}
