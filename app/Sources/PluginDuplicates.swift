import Foundation
import CryptoKit

enum PluginDuplicates {
    /// Hash content incrementally; directory entries include relative paths and
    /// sizes to avoid treating different framework layouts as equal.
    static func digest(_ url: URL) throws -> Data {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let root = try url.resourceValues(forKeys: keys)
        guard root.isSymbolicLink == false else { throw SayoError(L("Invalid plugin")) }
        var hash = SHA256()
        func feedFile(_ file: URL) throws {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            while true {
                let block = try handle.read(upToCount: 1024 * 1024) ?? Data()
                if block.isEmpty { break }
                hash.update(data: block)
            }
        }
        if root.isRegularFile == true {
            try feedFile(url)
        } else if root.isDirectory == true {
            var failed = false
            guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in failed = true; return false }) else { throw SayoError(L("Invalid plugin")) }
            var entries: [(String, URL, Int)] = []
            let prefix = url.standardizedFileURL.path + "/"
            for case let file as URL in enumerator {
                let values = try file.resourceValues(forKeys: keys)
                guard values.isSymbolicLink == false, file.standardizedFileURL.path.hasPrefix(prefix) else { throw SayoError(L("Invalid plugin")) }
                if values.isRegularFile == true {
                    entries.append((String(file.standardizedFileURL.path.dropFirst(prefix.count)), file, values.fileSize ?? 0))
                    guard entries.count <= 10000 else { throw SayoError(L("Invalid plugin")) }
                }
            }
            guard !failed else { throw SayoError(L("Invalid plugin")) }
            for (path, file, size) in entries.sorted(by: { $0.0 < $1.0 }) {
                let header = Data((path + "\0" + String(size) + "\0").utf8)
                hash.update(data: header)
                try feedFile(file)
            }
        } else { throw SayoError(L("Invalid plugin")) }
        return Data(hash.finalize())
    }

    static func matches(_ file: URL, among files: [URL]) throws -> [URL] {
        let reference = try digest(file)
        return files.filter { $0 != file && (try? digest($0)) == reference }
    }
}
