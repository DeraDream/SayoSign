// swiftc app/Sources/InstallLog.swift tests/InstallLogTest.swift -o /tmp/install-log-test
import Foundation

@main
struct InstallLogTest {
    @MainActor static func main() async {
        let log = InstallLog.shared
        let a = InstallTrace()
        let b = InstallTrace()
        let secret = UUID().uuidString
        let failure = NSError(domain: NSURLErrorDomain, code: -1001,
                              userInfo: [NSLocalizedDescriptionKey: "https://private.local/app.ipa?t=\(secret)"])
        let connection = InstallConnectionLog()
        connection.trace = a
        a.note("OTA start")
        b.note("Internal HTTP /ping")
        for _ in 0..<150 { connection.note("test") }
        connection.progress(512, size: 1024, stage: "progress")
        connection.response("200", error: failure)
        await drain()
        precondition(log.sessions == [a.id, b.id])
        precondition(log.entries.count == 154 && log.entries.first!.line.contains("OTA start"))
        precondition(log.entries[1].session == b.id && log.entries[2].session == a.id)
        let lines = log.entries.map(\.line).joined(separator: "\n")
        precondition(!lines.contains(secret) && !lines.contains("private.local"))
        precondition(lines.contains("50.0%") && lines.contains("MiB/s") && lines.contains("-1001"))
        precondition(lines.range(of: #"^\d\d:\d\d:\d\d\.\d{3} "#, options: .regularExpression) != nil)
        precondition(lines.contains("Σ") && lines.contains("T ") && lines.contains("Δ"))
        let firstCopy = log.displayedEntries(session: "")
        precondition(firstCopy.count == 154 && firstCopy.first!.line.contains("-1001"))
        b.note("new after first copy")
        await drain()
        let secondCopy = log.displayedEntries(session: "")
        precondition(secondCopy.count == 155 && secondCopy.first!.line.contains("new after first copy"))
        precondition(secondCopy.last!.line.contains("OTA start"))
        let filtered = log.displayedEntries(session: b.id)
        precondition(filtered.count == 2 && filtered.allSatisfy { $0.session == b.id })
        precondition(filtered.first!.line.contains("new after first copy"))
        a.note("queued before clear")
        log.clear()
        await drain()
        precondition(log.entries.isEmpty && log.sessions.isEmpty)
        precondition(log.displayedEntries(session: b.id).isEmpty)
        b.note("still active")
        await drain()
        precondition(log.entries.count == 1 && log.sessions == [b.id])
        print("PASS")
    }

    static func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
