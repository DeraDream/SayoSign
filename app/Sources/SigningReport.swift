import Foundation

/// Inspect the final payload, not the imported IPA (extensions and resources may have changed).
struct PackingAnalysis {
    private(set) var bytes: Int64 = 0
    private(set) var mediaBytes: Int64 = 0
    private(set) var files = 0
    private static let compressed: Set<String> = [
        "jpg", "jpeg", "heic", "png", "webp", "gif", "avif", "mp3", "m4a", "aac", "ogg",
        "mp4", "mov", "m4v", "webm", "zip", "gz", "xz", "7z", "woff2"
    ]

    var mediaRatio: Double { bytes == 0 ? 0 : Double(mediaBytes) / Double(bytes) }

    // Avoid expensive deflate passes on large or already compressed payloads.
    var recommendedLevel: Int {
        if mediaRatio >= 0.65 { return 1 }
        if bytes > 0 && bytes <= 32 * 1024 * 1024 && mediaRatio < 0.15 { return 9 }
        return 6
    }

    static func inspect(_ root: URL) -> Self? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        var incomplete = false
        guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            errorHandler: { _, _ in incomplete = true; return false }) else { return nil }
        var result = Self()
        for case let url as URL in entries {
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            guard values.isSymbolicLink != true, values.isRegularFile == true else { continue }
            guard let size = values.fileSize else { return nil }
            result.files += 1
            result.bytes += Int64(size)
            if compressed.contains(url.pathExtension.lowercased()) { result.mediaBytes += Int64(size) }
        }
        return incomplete ? nil : result
    }
}

/// Only fixed stage identifiers and numeric measurements enter the shareable report.
/// Raw engine errors can include a device identifier, path or account name.
struct SigningReport {
    enum Stage: String {
        case setup, profile, copy, resources, prepare, inject, sign, zip

        var titleKey: String {
            switch self {
            case .setup: return "Preparing"
            case .copy: return "Copying app"
            case .resources: return "Applying package edits"
            case .profile: return "Requesting profile from Apple"
            case .prepare: return "Patching Info.plist"
            case .inject: return "Injecting tweaks"
            case .sign: return "Signing binaries"
            case .zip: return "Packing IPA"
            }
        }
    }

    struct Step {
        let stage: Stage
        let started: TimeInterval
        var duration: TimeInterval?
    }

    let id = UUID()
    private(set) var steps: [Step]
    private(set) var elapsed: TimeInterval?
    private(set) var succeeded: Bool?
    private(set) var level: Int?
    private(set) var analysis: PackingAnalysis?
    private let start: TimeInterval

    init(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        start = now
        steps = [Step(stage: .setup, started: 0)]
    }

    func duration(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        elapsed ?? max(0, now - start)
    }

    mutating func advance(_ key: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard elapsed == nil, let stage = Stage(rawValue: key), steps.last?.stage != stage else { return }
        let time = duration(now: now)
        closeStep(at: time)
        steps.append(Step(stage: stage, started: time))
    }

    mutating func packing(level: Int, analysis: PackingAnalysis?) {
        guard elapsed == nil else { return }
        self.level = level
        self.analysis = analysis
    }

    mutating func finish(success: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard elapsed == nil else { return }
        let time = duration(now: now)
        closeStep(at: time)
        elapsed = time
        succeeded = success
    }

    var failureHintKey: String? {
        guard succeeded == false, let stage = steps.last?.stage else { return nil }
        switch stage {
        case .setup, .sign: return "Check the certificate, its profile and the selected permissions."
        case .profile: return "Check your connection, Apple ID session and registered device."
        case .copy, .zip: return "Check available storage, the source app and the output filename."
        case .resources: return "Review package edits and the icon, or reset that group and retry."
        case .prepare: return "Check the bundle ID and extension profiles in Advanced settings."
        case .inject: return "Review the selected plugins and retry without them."
        }
    }

    private mutating func closeStep(at time: TimeInterval) {
        let i = steps.count - 1
        steps[i].duration = max(0, time - steps[i].started)
    }
}
