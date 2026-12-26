import Foundation

/// Strict validation before handing a browser-uploaded framework ZIP to the
/// generic unzipper. Deliberately rejects ZIP64, symlinks and ambiguous paths.
enum FrameworkArchiveValidator {
    struct Failure: LocalizedError {
        let errorDescription: String? = "Invalid or unsafe framework archive."
    }
    static let sizeLimit: UInt64 = 512 * 1024 * 1024
    static let maxEntries = 4096

    static func validate(_ url: URL, maxExpandedBytes: UInt64 = sizeLimit) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size >= 22, size <= sizeLimit else { throw Failure() }
        func read(_ offset: UInt64, _ length: Int) throws -> Data {
            guard length >= 0, offset <= size, UInt64(length) <= size - offset else { throw Failure() }
            try handle.seek(toOffset: offset)
            let data = try handle.read(upToCount: length) ?? Data()
            guard data.count == length else { throw Failure() }
            return data
        }
        func u16(_ data: Data, _ at: Int) -> UInt16 {
            UInt16(data[at]) | UInt16(data[at + 1]) << 8
        }
        func u32(_ data: Data, _ at: Int) -> UInt32 {
            UInt32(u16(data, at)) | UInt32(u16(data, at + 2)) << 16
        }
        let tailCount = Int(min(size, 65557))
        let tail = try read(size - UInt64(tailCount), tailCount)
        guard let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: { u32(tail, $0) == 0x06054b50 }) else { throw Failure() }
        let comment = Int(u16(tail, end + 20))
        let count = Int(u16(tail, end + 10)), directorySize = UInt64(u32(tail, end + 12)), directoryOffset = UInt64(u32(tail, end + 16))
        let absoluteEnd = size - UInt64(tailCount) + UInt64(end)
        guard end + 22 + comment == tail.count, u16(tail, end + 4) == 0, u16(tail, end + 6) == 0,
              u16(tail, end + 8) == UInt16(count), (1...maxEntries).contains(count),
              directorySize <= 16 * 1024 * 1024, directoryOffset <= absoluteEnd,
              directorySize == absoluteEnd - directoryOffset else { throw Failure() }
        // Do not accept a ZIP64 locator immediately preceding the EOCD: the C
        // unzipper would otherwise use a different directory than we validated.
        if absoluteEnd >= 20, u32(try read(absoluteEnd - 20, 4), 0) == 0x07064b50 { throw Failure() }
        let directory = try read(directoryOffset, Int(directorySize))
        let expansionLimit = min(sizeLimit, maxExpandedBytes)
        var position = 0, expanded: UInt64 = 0
        var root: String?
        var names = Set<String>()
        var ranges: [(UInt64, UInt64)] = []
        var hasFrameworkContent = false
        for _ in 0..<count {
            guard position <= directory.count, directory.count - position >= 46, u32(directory, position) == 0x02014b50 else { throw Failure() }
            let flags = u16(directory, position + 8), method = u16(directory, position + 10)
            let compressed = UInt64(u32(directory, position + 20)), uncompressed = UInt64(u32(directory, position + 24))
            let nameLength = Int(u16(directory, position + 28)), extraLength = Int(u16(directory, position + 30)), commentLength = Int(u16(directory, position + 32))
            let external = u32(directory, position + 38), localOffset = UInt64(u32(directory, position + 42))
            let recordLength = 46 + nameLength + extraLength + commentLength
            guard nameLength > 0, nameLength <= 1024, recordLength <= directory.count - position,
                  flags & 0x41 == 0, method == 0 || method == 8,
                  compressed != UInt64(UInt32.max), uncompressed != UInt64(UInt32.max), localOffset != UInt64(UInt32.max),
                  expanded <= expansionLimit, uncompressed <= expansionLimit - expanded else { throw Failure() }
            expanded += uncompressed
            let nameData = directory.subdata(in: (position + 46)..<(position + 46 + nameLength))
            guard let name = String(data: nameData, encoding: .utf8), !name.hasPrefix("/"), !name.contains("\\"),
                  !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { throw Failure() }
            let components = name.split(separator: "/", omittingEmptySubsequences: false)
            guard components.enumerated().allSatisfy({ i, part in
                (i == components.count - 1 && part.isEmpty && name.hasSuffix("/")) || (!part.isEmpty && part != "." && part != "..")
            }), components.count <= 64, names.insert(name.lowercased()).inserted else { throw Failure() }
            let mode = (external >> 16) & 0xf000
            guard mode == 0 || mode == 0x8000 || mode == 0x4000 else { throw Failure() }
            if name.hasSuffix("/") { guard uncompressed == 0, mode != 0x8000 else { throw Failure() } }
            else { guard mode != 0x4000 else { throw Failure() } }
            let top = String(components[0])
            if top != "__MACOSX" {
                guard top.lowercased().hasSuffix(".framework"), top.count > ".framework".count else { throw Failure() }
                if let root { guard root == top else { throw Failure() } } else { root = top }
                if components.count > 1 && !name.hasSuffix("/") { hasFrameworkContent = true }
            }
            // ZIP64 extra fields could override sizes/offsets in the extractor.
            var extra = position + 46 + nameLength
            let extraEnd = extra + extraLength
            while extra < extraEnd {
                guard extraEnd - extra >= 4 else { throw Failure() }
                let tag = u16(directory, extra), length = Int(u16(directory, extra + 2))
                guard tag != 1, length <= extraEnd - extra - 4 else { throw Failure() }
                extra += 4 + length
            }
            guard localOffset <= directoryOffset, directoryOffset - localOffset >= 30 else { throw Failure() }
            let local = try read(localOffset, 30)
            guard u32(local, 0) == 0x04034b50, u16(local, 6) == flags, u16(local, 8) == method else { throw Failure() }
            let localNameLength = Int(u16(local, 26)), localExtraLength = Int(u16(local, 28))
            guard localNameLength == nameLength, try read(localOffset + 30, nameLength) == nameData else { throw Failure() }
            let dataOffset = localOffset + 30 + UInt64(localNameLength + localExtraLength)
            guard dataOffset <= directoryOffset, compressed <= directoryOffset - dataOffset else { throw Failure() }
            let dataEnd = dataOffset + compressed
            guard !ranges.contains(where: { localOffset < $0.1 && $0.0 < dataEnd }) else { throw Failure() }
            ranges.append((localOffset, dataEnd))
            position += recordLength
        }
        guard position == directory.count, hasFrameworkContent, let root else { throw Failure() }
        return root
    }
}
