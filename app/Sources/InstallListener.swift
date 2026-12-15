import Foundation
import Network

@MainActor
final class InstallListener {
    private(set) var listener: NWListener?
    private var preparing = false

    func stop() {
        listener?.cancel()
        listener = nil
    }

    func prepare(port: UInt16, parameters: () throws -> NWParameters,
                 log: @escaping (String) -> Void, accept: @escaping (NWConnection) -> Void,
                 probe: () async throws -> Bool) async throws {
        guard !preparing else { throw URLError(.resourceUnavailable) }
        preparing = true
        defer { preparing = false }
        let endpoint = NWEndpoint.Port(rawValue: port)!
        for attempt in 0...1 {
            try Task.checkCancellation()
            let current: NWListener
            if let existing = listener, existing.port == endpoint, case .ready = existing.state {
                current = existing
                log("Listener \(port) checking reuse")
            } else {
                if let old = listener { log("Listener \(port) replacing \(old.state)") }
                stop()
                let options = try parameters()
                options.requiredInterfaceType = .loopback
                options.allowLocalEndpointReuse = true
                current = try NWListener(using: options, on: endpoint)
                listener = current
                log("Listener \(port) #\(attempt) start")
                let started = ProcessInfo.processInfo.systemUptime
                current.stateUpdateHandler = { state in
                    let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1000
                    log("Listener \(port) #\(attempt) \(state) · " + String(format: "%.1f ms", elapsed))
                }
                current.newConnectionHandler = { [weak self, weak current] connection in
                    DispatchQueue.main.async { [weak self, weak current] in
                        guard let current, self?.listener === current else { connection.cancel(); return }
                        accept(connection)
                    }
                }
                current.start(queue: .main)
                for _ in 0..<80 {
                    guard listener === current else { throw CancellationError() }
                    switch current.state {
                    case .setup, .waiting:
                        try await Task.sleep(nanoseconds: 50_000_000)
                        continue
                    default: break
                    }
                    break
                }
            }
            guard listener === current else { throw CancellationError() }
            if case .ready = current.state, try await probe() {
                try Task.checkCancellation()
                if listener === current, case .ready = current.state {
                    log("Listener \(port) ready, check OK")
                    return
                }
            }
            guard listener === current else { throw CancellationError() }
            try Task.checkCancellation()
            log("Listener \(port) unavailable (\(current.state)), probe failed")
            stop()
        }
        throw URLError(.cannotConnectToHost)
    }
}
