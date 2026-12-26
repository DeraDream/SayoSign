import Foundation
import Combine
import Network
import UIKit
import Darwin

@MainActor
final class WirelessTransfer: ObservableObject {
    static let shared = WirelessTransfer()
    @Published private(set) var starting = false
    @Published private(set) var running = false
    @Published private(set) var address = ""
    @Published private(set) var code = ""
    @Published private(set) var records: [WirelessTransferRecord] = []
    @Published private(set) var errorMessage: String?

    var enabled: Bool { starting || running }
    var busy: Bool { records.contains(where: \.active) }
    private var server: WirelessTransferServer?
    private var generation = UUID()
    private var boundAddress = ""
    private var imports: [UUID: Task<Void, Never>] = [:]
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var observers: [NSObjectProtocol] = []
    private var catalogObservers = Set<AnyCancellable>()
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var backgroundGeneration = UUID()

    private init() {
        // Snapshot previous-process staging directories before a new service can
        // create any. Never sweep a live upload/import in a delayed cleanup task.
        let previous = ((try? FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory,
                                                                      includingPropertiesForKeys: nil)) ?? []).filter {
            $0.lastPathComponent.hasPrefix("Wireless-") && UUID(uuidString: String($0.lastPathComponent.dropFirst(9))) != nil
        }
        DispatchQueue.global(qos: .utility).async {
            for directory in previous { try? FileManager.default.removeItem(at: directory) }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self, self.enabled else { return }
                if path.status != .satisfied || Self.wifiAddress() != self.boundAddress {
                    self.stop(reason: L("Wi-Fi changed. Start wireless transfer again."))
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "dev.murk.sayosign.wireless.path"))
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.enterBackground() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.endBackgroundTask() }
        })
    }

    func start() {
        guard !enabled, !busy else { return }
        errorMessage = nil
        guard let ip = Self.wifiAddress() else {
            errorMessage = L("Connect this iPhone to Wi-Fi first.")
            return
        }
        guard let resource = Bundle.main.url(forResource: "WirelessTransfer", withExtension: "html"),
              let page = try? Data(contentsOf: resource) else {
            errorMessage = L("The transfer page could not be loaded.")
            return
        }
        let current = UUID()
        generation = current
        starting = true
        boundAddress = ip
        code = String(Int.random(in: 100000...999999))
        let service = WirelessTransferServer(address: ip, code: code, page: page) { [weak self] event in
            // Dispatch preserves transport event order (progress -> complete -> import).
            DispatchQueue.main.async {
                guard let self, self.generation == current else {
                    if case .uploaded(_, let file) = event { Self.removeUpload(file) }
                    return
                }
                self.handle(event)
            }
        }
        server = service
        refreshCatalog()
        let state = AppState.shared
        state.$signed.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshCatalog() }
        }.store(in: &catalogObservers)
        state.$library.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshCatalog() }
        }.store(in: &catalogObservers)
        service.start()
    }

    private func refreshCatalog() {
        guard let server else { return }
        let state = AppState.shared
        let signed: [WirelessTransferServer.SharedFile] = state.signed.compactMap { app in
            let parts = app.ipaFile.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == app.id.uuidString[...], !parts[1].isEmpty,
                  parts[1] != ".", parts[1] != ".." else { return nil }
            let url = state.ipaURL(app)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink == false, let size = values.fileSize, size > 0 else { return nil }
            return WirelessTransferServer.SharedFile(id: app.id, name: app.name, size: Int64(size), url: url)
        }
        let imported = state.library.map { WirelessTransferServer.CatalogApp(name: $0.name, bundleID: $0.bundleID, version: $0.version) }
        server.updateCatalog(sharedFiles: signed, importedApps: imported)
    }

    func stop(reason: String? = nil) {
        generation = UUID()
        server?.stop()
        server = nil
        catalogObservers.removeAll()
        starting = false
        running = false
        address = ""
        code = ""
        errorMessage = reason
        for i in records.indices where records[i].stage == .uploading ||
            (records[i].stage == .importing && imports[records[i].id] == nil) {
            records[i].stage = .failed
            records[i].error = L("Transfer stopped.")
        }
        // An already uploaded IPA may still be importing; do not delete it or cancel its commit.
        endBackgroundTask()
    }

    private func handle(_ event: WirelessTransferServer.Event) {
        switch event {
        case .ready(let port):
            starting = false
            running = true
            address = "http://\(boundAddress):\(port)"
        case .failed(let message):
            stop(reason: L("Could not start wireless transfer. Check Wi-Fi and Local Network permission in Settings.") + "\n" + message)
        case .record(let record): update(record)
        case .uploaded(let id, let file):
            guard let service = server, let record = records.first(where: { $0.id == id }) else {
                Self.removeUpload(file)
                return
            }
            imports[id] = Task {
                defer { Self.removeUpload(file); imports[id] = nil }
                var result = record
                do {
                    if file.lastPathComponent.lowercased().hasSuffix(".framework.zip") {
                        _ = try await Task.detached(priority: .utility) { try FrameworkArchiveImporter.importArchive(file) }.value
                    } else if SigningAssets.isPlugin(file) {
                        _ = try await Task.detached(priority: .utility) { try SigningAssets.store(file) }.value
                    } else {
                        try await AppState.shared.importTransferredIPA(file, name: record.name)
                    }
                    result.stage = .imported
                } catch {
                    result.stage = .failed
                    if error is FrameworkArchiveValidator.Failure {
                        result.error = L("Invalid framework ZIP. Check that it contains one matching framework, is within the size limit, and has no symlinks, unsafe paths or ZIP64.")
                    } else { result.error = error.localizedDescription }
                }
                update(result)
                service.finishImport(id, error: result.error)
            }
        }
    }

    private func update(_ record: WirelessTransferRecord) {
        if let index = records.firstIndex(where: { $0.id == record.id }) { records[index] = record }
        else { records.insert(record, at: 0) }
        while records.count > 50, let index = records.lastIndex(where: { !$0.active }) { records.remove(at: index) }
    }

    private func enterBackground() {
        guard enabled, backgroundTask == .invalid else { return }
        let current = UUID()
        backgroundGeneration = current
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Wireless transfer") { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.backgroundGeneration == current, self.backgroundTask != .invalid else { return }
                self.stop(reason: L("Background time expired. Keep SayoSign open and start transfer again."))
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
        backgroundGeneration = UUID()
    }

    private static func removeUpload(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private static func wifiAddress() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return nil }
        defer { freeifaddrs(interfaces) }
        var current = interfaces
        while let item = current {
            defer { current = item.pointee.ifa_next }
            guard String(cString: item.pointee.ifa_name) == "en0",
                  item.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: name)
            if !ip.hasPrefix("169.254."), !ip.hasPrefix("127."), ip != "0.0.0.0" { return ip }
        }
        return nil
    }
}
