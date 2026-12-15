// swiftc app/Sources/InstallListener.swift tests/InstallListenerTest.swift -o /tmp/listener-test
import Foundation
import Network

@main
struct InstallListenerTest {
    @MainActor static func main() async throws {
        let server = InstallListener()
        defer { server.stop() }
        let port = UInt16.random(in: 50000...64000)
        let url = URL(string: "http://127.0.0.1:\(port)/ping")!
        var probes = 0
        var held: NWConnection?
        func prepare(failures: Int = 0) async throws {
            var remaining = failures
            try await server.prepare(port: port, parameters: { .tcp }, log: { print($0) }, accept: { c in
                c.start(queue: .main)
                c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                    if let data, String(decoding: data, as: UTF8.self).hasPrefix("GET /slow ") {
                        DispatchQueue.main.async { held = c }
                        return
                    }
                    let reply = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"
                    c.send(content: Data(reply.utf8), completion: .contentProcessed { _ in c.cancel() })
                }
            }, probe: {
                guard case .ready = server.listener?.state else { fatalError("early probe") }
                probes += 1
                if remaining > 0 { remaining -= 1; return false }
                let data = try? await URLSession.shared.data(from: url).0
                return data == Data("ok".utf8)
            })
        }
        try await prepare()
        let first = server.listener!
        try await prepare()
        precondition(server.listener === first && probes == 2)
        first.cancel()
        try await Task.sleep(nanoseconds: 100_000_000)
        precondition(server.listener != nil)
        guard case .cancelled = first.state else { fatalError("expected stale listener") }
        try await prepare()
        let second = server.listener!
        precondition(second !== first)
        let slow = Task { try await URLSession.shared.data(from: url.deletingLastPathComponent().appendingPathComponent("slow")) }
        for _ in 0..<100 where held == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        guard let connection = held else { fatalError("missing active connection") }
        try await prepare(failures: 1)
        let reply = "HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\ndone"
        connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
        let result = try await slow.value
        precondition(result.0 == Data("done".utf8))
        precondition(server.listener !== second)
        let before = probes
        do {
            try await prepare(failures: 2)
            fatalError("unreachable server accepted")
        } catch {
            precondition(probes == before + 2 && server.listener == nil)
        }
        print("PASS")
    }
}
