import XCTest
@testable import SayoSign

final class DownloadQueuePolicyTests: XCTestCase {
    func testFIFOConcurrencyAndScheduledRetry() {
        let url = URL(string: "https://example.org/app.ipa")!
        let now = Date()
        let a = BackgroundDownload(id: UUID(), name: "a", url: url, repo: nil, confirmedID: nil, status: .queued)
        let b = BackgroundDownload(id: UUID(), name: "b", url: url, repo: nil, confirmedID: nil, status: .queued)
        var c = BackgroundDownload(id: UUID(), name: "c", url: url, repo: nil, confirmedID: nil, status: .queued)
        c.retryAt = now.addingTimeInterval(30)
        let records = [c, b, a] // New records are inserted at the front.
        XCTAssertEqual(DownloadQueuePolicy.ready(records, active: [], limit: 1, now: now), [a.id])
        XCTAssertEqual(DownloadQueuePolicy.ready(records, active: [a.id], limit: 2, now: now), [b.id])
        XCTAssertEqual(DownloadQueuePolicy.ready(records, active: [], limit: 5, now: now), [a.id, b.id])
        XCTAssertEqual(DownloadQueuePolicy.ready(records, active: [], limit: 5, now: now.addingTimeInterval(31)), [a.id, b.id, c.id])
    }

    func testImportRowsUseTaskIdentityNotDisplayName() {
        let first = UUID(), second = UUID()
        let importA = DownloadTask(name: "Same name", importing: true, progress: 0.3, backgroundID: first)
        let importB = DownloadTask(name: "Same name", importing: true, progress: 0.8, backgroundID: second)
        let manual = DownloadTask(name: "Same name", importing: true)
        let tasks = [importA, manual, importB]
        XCTAssertEqual(DownloadPresentation.standalone(tasks), [manual])
        XCTAssertEqual(DownloadPresentation.importTask(for: first, in: tasks)?.progress, 0.3)
        XCTAssertEqual(DownloadPresentation.importTask(for: second, in: tasks)?.progress, 0.8)
        XCTAssertNil(DownloadPresentation.importTask(for: UUID(), in: tasks))
    }

    func testTransientRetryIsBounded() {
        let transient = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        XCTAssertEqual(DownloadQueuePolicy.retryDelay(error: transient, attempts: 0), 5)
        XCTAssertEqual(DownloadQueuePolicy.retryDelay(error: transient, attempts: 1), 10)
        XCTAssertEqual(DownloadQueuePolicy.retryDelay(error: transient, attempts: 2), 20)
        XCTAssertNil(DownloadQueuePolicy.retryDelay(error: transient, attempts: 3))
        XCTAssertNil(DownloadQueuePolicy.retryDelay(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled), attempts: 0))
    }
}
