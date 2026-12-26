import Foundation
import UIKit
import UserNotifications

struct BackgroundDownload: Codable, Identifiable {
    enum Status: String, Codable { case queued, downloading, paused, ready, importing, failed, completed }
    var id: UUID
    var name: String
    var url: URL
    var repo: RepoApp?
    var confirmedID: UUID?
    var status: Status
    var received: Int64 = 0
    var expected: Int64 = 0
    var error: String?
    var retryCount: Int?
    var retryAt: Date?
    var finishedAt: Date?
}

/// A stable background session and durable manifest allow iOS to reconnect after
/// suspension or relaunch. Completed files live outside the temporary work tree.
@MainActor
final class BackgroundDownloads: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = BackgroundDownloads()
    static let identifier = "dev.murk.sayosign.downloads"
    @Published private(set) var records: [BackgroundDownload] = []
    @Published private(set) var speeds: [UUID: Double] = [:]
    @Published var maxConcurrent: Int {
        didSet {
            let value = min(5, max(1, maxConcurrent))
            if value != maxConcurrent { maxConcurrent = value; return }
            UserDefaults.standard.set(value, forKey: "downloads.maxConcurrent")
            schedule()
        }
    }
    private var samples: [UUID: (Int64, TimeInterval)] = [:]
    private var retryTimer: Task<Void, Never>?
    private var tasks: [UUID: URLSessionDownloadTask] = [:]
    private var importing = Set<UUID>()
    private var pausing = Set<UUID>()
    private var completion: (() -> Void)?
    private var unreadable = false
    private var root: URL { Paths.dir("Downloads") }
    private var manifest: URL { root.appendingPathComponent("manifest.json") }
    private func payload(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".ipa") }
    private func resumeFile(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".resume") }
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    private override init() {
        let configured = UserDefaults.standard.integer(forKey: "downloads.maxConcurrent")
        maxConcurrent = configured == 0 ? 3 : min(5, max(1, configured))
        super.init()
        if FileManager.default.fileExists(atPath: manifest.path) {
            do { records = try JSONDecoder().decode([BackgroundDownload].self, from: Data(contentsOf: manifest)) }
            catch { unreadable = true }
        }
        session.getAllTasks { [weak self] all in
            DispatchQueue.main.async { self?.recover(all) }
        }
    }

    private func persist() throws {
        guard !unreadable else { throw SayoError(L("Download history could not be read; the original file was preserved.")) }
        try JSONEncoder().encode(records).write(to: manifest, options: .atomic)
    }
    private func index(_ id: UUID) -> Int? { records.firstIndex { $0.id == id } }
    private func saveOrReport() {
        do { try persist() } catch { AppState.shared.show(error.localizedDescription) }
        DownloadActivityCoordinator.shared.sync(records, force: true)
    }

    func start(url: URL, name: String, repo: RepoApp?, confirmedID: UUID?) throws {
        guard !unreadable else { throw SayoError(L("Download history could not be read; the original file was preserved.")) }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { throw SayoError(L("Invalid URL")) }
        guard !records.contains(where: { item in
            guard item.status != .failed && item.status != .completed else { return false }
            if item.url == url { return true }
            if let repo, repo.bundleID.isEmpty, item.repo?.sourceID == repo.sourceID { return true }
            guard let bundle = repo?.bundleID, !bundle.isEmpty, let other = item.repo?.bundleID else { return false }
            return other.caseInsensitiveCompare(bundle) == .orderedSame
        }) else { return }
        let item = BackgroundDownload(id: UUID(), name: name, url: url, repo: repo, confirmedID: confirmedID, status: .queued)
        records.insert(item, at: 0)
        do { try persist() } catch { records.removeAll { $0.id == item.id }; throw error }
        schedule()
    }

    private func schedule() {
        retryTimer?.cancel(); retryTimer = nil
        let now = Date()
        let ready = DownloadQueuePolicy.ready(records, active: Set(tasks.keys), limit: maxConcurrent, now: now)
        for id in ready { launch(id) }
        if let next = records.filter({ $0.status == .queued }).compactMap(\.retryAt).filter({ $0 > now }).min() {
            retryTimer = Task { [weak self] in
                let delay = max(0, next.timeIntervalSinceNow)
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.schedule()
            }
        }
        DownloadActivityCoordinator.shared.sync(records, force: true)
    }

    private func launch(_ id: UUID) {
        guard let i = index(id), records[i].status == .queued, tasks[id] == nil else { return }
        var request = URLRequest(url: records[i].url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("SayoSign/1.0", forHTTPHeaderField: "User-Agent")
        let data = try? Data(contentsOf: resumeFile(id))
        let task = data.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: request)
        if data != nil { try? FileManager.default.removeItem(at: resumeFile(id)) }
        task.taskDescription = id.uuidString
        tasks[id] = task
        records[i].status = .downloading; records[i].error = nil; records[i].retryAt = nil
        saveOrReport()
        task.resume()
    }

    func pause(_ id: UUID) {
        guard let i = index(id) else { return }
        if records[i].status == .queued {
            records[i].status = .paused; records[i].retryAt = nil; saveOrReport(); schedule(); return
        }
        guard let task = tasks[id], records[i].status == .downloading else { return }
        pausing.insert(id)
        records[i].status = .paused; saveOrReport()
        task.cancel { [weak self] data in
            DispatchQueue.main.async {
                guard let self else { return }
                if let data { try? data.write(to: self.resumeFile(id), options: .atomic) }
                self.tasks[id] = nil
                self.pausing.remove(id)
                self.speeds[id] = nil; self.samples[id] = nil
                self.objectWillChange.send()
                self.schedule()
            }
        }
    }
    func isPausing(_ id: UUID) -> Bool { pausing.contains(id) }

    func retryNow(_ id: UUID) {
        guard let i = index(id), records[i].status == .queued, records[i].retryAt != nil else { return }
        records[i].retryAt = nil
        records[i].error = nil
        saveOrReport()
        schedule()
    }

    func resume(_ id: UUID) {
        guard let i = index(id), [.paused, .failed].contains(records[i].status), tasks[id] == nil, !pausing.contains(id) else { return }
        if FileManager.default.fileExists(atPath: payload(id).path) {
            records[i].status = .ready; saveOrReport(); importReady(id)
        } else {
            records[i].status = .queued; records[i].retryCount = 0; records[i].retryAt = nil
            saveOrReport(); schedule()
        }
    }
    func remove(_ id: UUID) {
        guard let i = index(id), records[i].status != .importing, !pausing.contains(id) else { return }
        tasks.removeValue(forKey: id)?.cancel()
        DownloadActivityCoordinator.shared.end(id, status: L(records[i].status == .completed ? "Imported" : "Cancelled"))
        records.remove(at: i); saveOrReport()
        try? FileManager.default.removeItem(at: payload(id))
        try? FileManager.default.removeItem(at: resumeFile(id))
        speeds[id] = nil; samples[id] = nil
        schedule()
    }

    private func recover(_ all: [URLSessionTask]) {
        for task in all {
            guard let download = task as? URLSessionDownloadTask, let description = task.taskDescription,
                  let id = UUID(uuidString: description), let i = index(id),
                  [.downloading, .paused].contains(records[i].status), task.state == .running || task.state == .suspended else { continue }
            tasks[id] = download
            if records[i].status == .paused {
                // A termination can interrupt pause before its resume token is saved.
                records[i].status = .downloading
                pause(id)
            }
        }
        for i in records.indices {
            let id = records[i].id
            if records[i].status != .completed && FileManager.default.fileExists(atPath: payload(id).path) { records[i].status = .ready }
            else if records[i].status == .downloading && tasks[id] == nil {
                records[i].status = .failed; records[i].error = L("Download interrupted. Retry to continue.")
            } else if records[i].status == .importing { records[i].status = .failed }
        }
        saveOrReport()
        for record in records where record.status == .ready { importReady(record.id) }
        schedule()
    }

    private func isCurrent(_ task: URLSessionTask, id: UUID) -> Bool {
        if let current = tasks[id] { return current.taskIdentifier == task.taskIdentifier }
        // A relaunched background session can deliver events before getAllTasks.
        guard !pausing.contains(id), let i = index(id), records[i].status == .downloading,
              let download = task as? URLSessionDownloadTask else { return false }
        tasks[id] = download
        return true
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)), let i = index(id),
              isCurrent(downloadTask, id: id), records[i].status == .downloading else { return }
        records[i].received = totalBytesWritten; records[i].expected = totalBytesExpectedToWrite
        let now = ProcessInfo.processInfo.systemUptime
        if let sample = samples[id], now - sample.1 >= 1 {
            let elapsed = now - sample.1
            speeds[id] = max(0, Double(totalBytesWritten - sample.0) / elapsed)
            samples[id] = (totalBytesWritten, now)
        } else if samples[id] == nil { samples[id] = (totalBytesWritten, now) }
        DownloadActivityCoordinator.shared.sync(records)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)), let i = index(id),
              isCurrent(downloadTask, id: id),
              records[i].status != .paused, records[i].status != .importing else { return }
        guard let response = downloadTask.response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            records[i].status = .failed; records[i].error = L("Download failed")
            try? FileManager.default.removeItem(at: resumeFile(id))
            saveOrReport(); return
        }
        do {
            try FileManager.default.moveItem(at: location, to: payload(id))
            records[i].status = .ready; saveOrReport()
            importReady(id)
        } catch { records[i].status = .failed; records[i].error = error.localizedDescription; saveOrReport() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription.flatMap(UUID.init(uuidString:)), let i = index(id),
              isCurrent(task, id: id) else { return }
        tasks[id] = nil
        speeds[id] = nil; samples[id] = nil
        defer { schedule() }
        guard let error, records[i].status == .downloading else { return }
        let ns = error as NSError
        if let data = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? data.write(to: resumeFile(id), options: .atomic)
        } else {
            // An invalid or expired resume token must not trap the user in a retry loop.
            try? FileManager.default.removeItem(at: resumeFile(id))
        }
        let attempts = records[i].retryCount ?? 0
        if let delay = DownloadQueuePolicy.retryDelay(error: ns, attempts: attempts) {
            records[i].retryCount = attempts + 1
            records[i].retryAt = Date().addingTimeInterval(delay)
            records[i].status = .queued
        } else { records[i].status = .failed }
        records[i].error = error.localizedDescription; saveOrReport()
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        completion?(); completion = nil
    }
    func handleEvents(_ completion: @escaping () -> Void) { self.completion = completion }

    func enableNotifications() async throws {
        _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    private func notifyCompletion(_ name: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = L("Download complete")
            content.body = LF("Imported %@", name)
            content.sound = .default
            center.add(UNNotificationRequest(identifier: "download." + UUID().uuidString, content: content, trigger: nil))
        }
    }

    private func importReady(_ id: UUID) {
        guard let i = index(id), records[i].status == .ready, importing.insert(id).inserted else { return }
        let record = records[i]
        records[i].status = .importing; saveOrReport()
        Task {
            defer { importing.remove(id) }
            let task = DownloadTask(name: record.name, importing: true, backgroundID: id)
            AppState.shared.downloads.append(task)
            defer { AppState.shared.downloads.removeAll { $0.id == task.id } }
            do {
                try await AppState.shared.unpack(payload(id), source: record.url.host ?? "web", taskID: task.id,
                                                 repo: record.repo, confirmedID: record.confirmedID, validateDownload: true)
                DownloadActivityCoordinator.shared.end(id, status: L("Imported"))
                if let i = index(id) {
                    records[i].status = .completed; records[i].finishedAt = Date(); records[i].error = nil
                    while records.filter({ $0.status == .completed }).count > 100,
                          let old = records.lastIndex(where: { $0.status == .completed }) { records.remove(at: old) }
                    saveOrReport()
                }
                notifyCompletion(record.name)
                try? FileManager.default.removeItem(at: payload(id))
                try? FileManager.default.removeItem(at: resumeFile(id))
            } catch {
                if let i = index(id) { records[i].status = .failed; records[i].error = error.localizedDescription; saveOrReport() }
            }
        }
    }
}

final class BackgroundDownloadAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundDownloads.identifier else { completionHandler(); return }
        BackgroundDownloads.shared.handleEvents(completionHandler)
    }
}
