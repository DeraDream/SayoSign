import Foundation
import Combine

// Only display identifiers and sanitized event text enter the log, never the OTA token.
@MainActor
final class InstallLog: ObservableObject {
    static let shared = InstallLog()
    struct Entry: Identifiable {
        let id: Int
        let session: String
        let line: String
    }

    @Published private(set) var entries: [Entry] = []
    private(set) var sessions: [String] = []
    private var previous: [String: TimeInterval] = [:]
    private var clearedAt: TimeInterval = 0
    private var sequence = 0
    private let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    func displayedEntries(session: String) -> [Entry] {
        entries.reversed().filter { session.isEmpty || $0.session == session }
    }

    func clear() {
        clearedAt = ProcessInfo.processInfo.systemUptime
        sessions.removeAll()
        previous.removeAll()
        entries.removeAll()
    }

    func append(_ trace: InstallTrace, _ message: String, date: Date, time: TimeInterval, since: TimeInterval?) {
        guard time >= clearedAt else { return }
        if previous[trace.id] == nil { sessions.append(trace.id) }
        let base = since ?? previous[trace.id] ?? trace.start
        previous[trace.id] = time
        let timing = String(format: "%@ %.1f ms | Σ %.1f ms", since == nil ? "Δ" : "T",
                            (time - base) * 1000, (time - trace.start) * 1000)
        sequence += 1
        entries.append(Entry(id: sequence, session: trace.id,
                             line: "\(clock.string(from: date)) [\(trace.id)] \(message)  \(timing)"))
    }
}

final class InstallTrace: Sendable {
    static let server = InstallTrace(id: "Server")
    let id: String
    let start = ProcessInfo.processInfo.systemUptime

    init(id: String = "OTA-" + UUID().uuidString.prefix(8)) { self.id = id }

    func note(_ message: String, since: TimeInterval? = nil) {
        let time = ProcessInfo.processInfo.systemUptime
        let date = Date()
        DispatchQueue.main.async {
            InstallLog.shared.append(self, message, date: date, time: time, since: since)
        }
    }

    static func error(_ error: Error) -> String {
        let e = error as NSError
        let known = [NSURLErrorDomain, NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain]
        return "\(known.contains(e.domain) ? e.domain : "Error") \(e.code)"
    }
}

// Accessed only on the server's serial queue.
final class InstallConnectionLog {
    let id = String(UUID().uuidString.prefix(6))
    let opened = ProcessInfo.processInfo.systemUptime
    var trace = InstallTrace.server
    var request = ProcessInfo.processInfo.systemUptime
    var reason = "cancelled"
    var method = "HTTP"

    func note(_ message: String, since: TimeInterval? = nil) {
        trace.note("C\(id) \(message)", since: since)
    }

    func response(_ status: String, error: Error?) {
        reason = error.map { "send failed: \(InstallTrace.error($0))" } ?? "response sent"
        note("\(method) HTTP \(status) \(reason)", since: request)
    }

    func progress(_ sent: Int64, size: Int64, stage: String) {
        let elapsed = ProcessInfo.processInfo.systemUptime - request
        let speed = elapsed > 0 ? Double(sent) / 1048576 / elapsed : 0
        let percent = size > 0 ? Double(sent) * 100 / Double(size) : 0
        note(String(format: "IPA %@ %.1f%% %lld/%lld B · avg %.2f MiB/s", stage, percent, sent, size, speed),
             since: request)
    }
}
