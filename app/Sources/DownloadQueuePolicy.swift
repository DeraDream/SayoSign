import Foundation

/// Pure scheduling policy, separate from URLSession callbacks and persistence.
enum DownloadQueuePolicy {
    static func ready(_ records: [BackgroundDownload], active: Set<UUID>, limit: Int, now: Date) -> [UUID] {
        let available = max(0, min(5, max(1, limit)) - active.count)
        return records.reversed().filter {
            $0.status == .queued && !active.contains($0.id) && ($0.retryAt == nil || $0.retryAt! <= now)
        }.prefix(available).map(\.id)
    }

    static func retryDelay(error: NSError, attempts: Int) -> TimeInterval? {
        let transient = error.domain == NSURLErrorDomain && [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost, NSURLErrorNotConnectedToInternet].contains(error.code)
        guard transient, (0..<3).contains(attempts) else { return nil }
        return pow(2, Double(attempts)) * 5
    }
}
