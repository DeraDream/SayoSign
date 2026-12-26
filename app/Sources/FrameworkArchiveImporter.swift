import Foundation

/// Imports only validated, single-framework archives received over the LAN.
enum FrameworkArchiveImporter {
    static func importArchive(_ file: URL) throws -> URL {
        let fm = FileManager.default
        let tempFree = (try fm.attributesOfFileSystem(forPath: Paths.work.path)[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0
        let assetFree = (try fm.attributesOfFileSystem(forPath: Paths.support.path)[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0
        let free = min(tempFree, assetFree), reserve: UInt64 = 256 * 1024 * 1024
        guard free > reserve else { throw SayoError(L("Not enough free space on the iPhone.")) }
        // Extraction and the final asset copy coexist until the import succeeds.
        let root = try FrameworkArchiveValidator.validate(file, maxExpandedBytes: (free - reserve) / 2)
        guard file.lastPathComponent.lowercased() == (root + ".zip").lowercased() else {
            throw SayoError(L("Archive filename must match the contained framework."))
        }
        let work = Paths.work.appendingPathComponent("framework-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: work) }
        try SayoCore.unzip(file, to: work)
        let framework = work.appendingPathComponent(root, isDirectory: true)
        let values = try framework.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else { throw SayoError(L("Invalid plugin")) }
        // Do not silently accept a renamed ZIP or a framework without a readable executable.
        _ = try PluginInspection.inspect(framework)
        return try SigningAssets.store(framework)
    }
}
