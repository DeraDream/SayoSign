import Foundation

/// Bounded, read-only Mach-O metadata inspection. Unsupported archives are not
/// treated as dependency-free; actual compatibility is still decided by signing.
struct PluginInspection {
    var architectures: [String] = []
    var dependencies: [String] = []
    var deb: DebControlMetadata?

    enum DependencyStatus: Equatable { case system, hook, inLibrary, unresolved }

    private static let hookDependencies: Set<String> = [
        "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
        "/var/jb/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
        "@rpath/CydiaSubstrate.framework/CydiaSubstrate",
        "/usr/lib/libsubstrate.dylib", "/var/jb/usr/lib/libsubstrate.dylib", "@rpath/libsubstrate.dylib",
        "/usr/lib/libsubstitute.dylib", "/usr/lib/libsubstitute.0.dylib", "/var/jb/usr/lib/libsubstitute.dylib",
        "/usr/lib/libhooker.dylib", "/var/jb/usr/lib/libhooker.dylib",
        "/usr/lib/libellekit.dylib", "/var/jb/usr/lib/libellekit.dylib", "@rpath/libellekit.dylib",
        "/usr/lib/libblackjack.dylib", "/var/jb/usr/lib/libblackjack.dylib"
    ]

    static func dependencyStatus(_ dependency: String, library: [URL]) -> DependencyStatus {
        if hookDependencies.contains(dependency) { return .hook }
        if dependency.hasPrefix("/System/Library/") || dependency.hasPrefix("/usr/lib/") { return .system }
        let name = URL(fileURLWithPath: dependency).lastPathComponent.lowercased()
        if library.contains(where: { file in
            file.lastPathComponent.lowercased() == name || file.deletingPathExtension().lastPathComponent.lowercased() == name
        }) { return .inLibrary }
        return .unresolved
    }

    static func dependencyHint(_ dependency: String, library: [URL]) -> String {
        switch dependencyStatus(dependency, library: library) {
        case .system: return L("System library")
        case .hook: return L("Hook compatibility dependency")
        case .inLibrary: return L("Found in plugin library; verify at runtime")
        case .unresolved: return L("Not found in plugin library; may be supplied by the app or system")
        }
    }

    static func inspect(_ url: URL) throws -> Self {
        if url.pathExtension.lowercased() == "deb" {
            var result = Self()
            result.deb = try DebControlMetadata.read(url)
            return result
        }
        var binary = url
        if url.pathExtension.lowercased() == "framework" {
            let plist = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
            let name = (plist?["CFBundleExecutable"] as? String) ?? url.deletingPathExtension().lastPathComponent
            guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else { throw SayoError(L("Invalid plugin")) }
            binary = url.appendingPathComponent(name)
            let root = url.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            guard binary.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root) else { throw SayoError(L("Invalid plugin")) }
        }
        let file = try FileHandle(forReadingFrom: binary)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        func read(_ offset: UInt64, _ count: Int) throws -> Data {
            guard offset <= size, UInt64(count) <= size - offset else { throw SayoError(L("Invalid plugin")) }
            try file.seek(toOffset: offset)
            let data = try file.read(upToCount: count) ?? Data()
            guard data.count == count else { throw SayoError(L("Invalid plugin")) }
            return data
        }
        func word(_ data: Data, _ offset: Int, big: Bool = false) -> UInt32 {
            let b = [UInt8](data[offset..<(offset + 4)])
            return big ? (UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])) :
                (UInt32(b[3]) << 24 | UInt32(b[2]) << 16 | UInt32(b[1]) << 8 | UInt32(b[0]))
        }
        let head = try read(0, 8)
        var offsets: [UInt64] = [0]
        if word(head, 0, big: true) == 0xcafebabe {
            let count = Int(word(head, 4, big: true))
            guard (1...32).contains(count) else { throw SayoError(L("Invalid plugin")) }
            let table = try read(8, count * 20)
            offsets = (0..<count).map { UInt64(word(table, $0 * 20 + 8, big: true)) }
        }
        var result = Self()
        for offset in offsets {
            let header = try read(offset, 32)
            let magic = word(header, 0)
            guard magic == 0xfeedfacf || magic == 0xfeedface else { throw SayoError(L("Invalid plugin")) }
            let cpu = word(header, 4), subtype = word(header, 8) & 0x00ffffff
            let arch = cpu == 0x0100000c ? (subtype == 2 ? "arm64e" : "arm64") : cpu == 12 ? "arm" : cpu == 0x01000007 ? "x86_64" : String(format: "0x%08x", cpu)
            if !result.architectures.contains(arch) { result.architectures.append(arch) }
            let count = Int(word(header, 16)), length = Int(word(header, 20))
            guard count <= 65536, length <= 16 * 1024 * 1024 else { throw SayoError(L("Invalid plugin")) }
            let commands = try read(offset + UInt64(magic == 0xfeedfacf ? 32 : 28), length)
            var pos = 0
            for _ in 0..<count {
                guard pos <= commands.count, commands.count - pos >= 8 else { throw SayoError(L("Invalid plugin")) }
                let command = word(commands, pos), n = Int(word(commands, pos + 4))
                guard n >= 8, n <= commands.count - pos else { throw SayoError(L("Invalid plugin")) }
                if [UInt32(0xc), 0x80000018, 0x8000001f, 0x80000023].contains(command), n >= 24 {
                    let start = Int(word(commands, pos + 8))
                    if start >= 24 && start < n {
                        let bytes = commands[(pos + start)..<(pos + n)].prefix { $0 != 0 }
                        if let name = String(data: Data(bytes), encoding: .utf8), !name.isEmpty, !result.dependencies.contains(name) { result.dependencies.append(name) }
                    }
                }
                pos += n
            }
        }
        return result
    }
}
