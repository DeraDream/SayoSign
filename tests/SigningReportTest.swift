// swiftc app/Sources/SigningReport.swift tests/SigningReportTest.swift -o /tmp/signing-report-test
import Foundation

@main
struct SigningReportTest {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let payload = root.appendingPathComponent("Payload/A.app")
        try fm.createDirectory(at: payload, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        precondition(PackingAnalysis.inspect(root)?.recommendedLevel == 6)
        let document = payload.appendingPathComponent("a.txt")
        try Data(repeating: 0, count: 100).write(to: document)
        try fm.createSymbolicLink(at: payload.appendingPathComponent("link.mp4"), withDestinationURL: document)
        let text = PackingAnalysis.inspect(root)!
        precondition(text.recommendedLevel == 9 && text.files == 1 && text.mediaRatio == 0)
        let media = payload.appendingPathComponent("VIDEO.MP4")
        try Data(repeating: 0, count: 100).write(to: media)
        precondition(PackingAnalysis.inspect(root)?.recommendedLevel == 6)
        try Data(repeating: 0, count: 300).write(to: media)
        let mixed = PackingAnalysis.inspect(root)!
        precondition(mixed.files == 2 && mixed.bytes == 400 && mixed.mediaRatio == 0.75)
        precondition(mixed.recommendedLevel == 1)
        let file = try FileHandle(forWritingTo: document)
        try file.truncate(atOffset: 33 * 1024 * 1024)
        try file.close()
        precondition(PackingAnalysis.inspect(root)?.recommendedLevel == 6)

        var report = SigningReport(now: 10)
        report.advance("profile", now: 10.5)
        report.advance("copy", now: 11)
        report.advance("prepare", now: 12)
        report.advance("private/path", now: 12.5)
        report.advance("sign", now: 13)
        report.advance("sign", now: 13.5)
        report.advance("zip", now: 14)
        report.packing(level: 1, analysis: mixed)
        report.finish(success: true, now: 15)
        report.advance("inject", now: 16)
        report.finish(success: false, now: 17)
        precondition(report.steps.map(\.stage) == [.setup, .profile, .copy, .prepare, .sign, .zip])
        precondition(report.steps.compactMap(\.duration) == [0.5, 0.5, 1, 1, 1, 1])
        precondition(report.succeeded == true && report.duration(now: 20) == 5)
        precondition(report.level == 1 && report.analysis?.files == 2 && report.failureHintKey == nil)
        var failedEdit = SigningReport(now: 10)
        failedEdit.advance("resources", now: 11)
        failedEdit.finish(success: false, now: 12)
        precondition(failedEdit.failureHintKey?.contains("package edits") == true)
        var retry = SigningReport(now: 20)
        precondition(retry.id != report.id && retry.level == nil && retry.elapsed == nil)
        retry.finish(success: false, now: 21)
        precondition(retry.succeeded == false && retry.steps.count == 1 && retry.elapsed == 1)
        print("PASS")
    }
}
