import Foundation

// swiftc app/Sources/FrameworkArchiveValidator.swift tests/FrameworkArchiveValidatorTest.swift -o framework-zip-test
@main
struct FrameworkArchiveValidatorTest {
    struct Entry {
        var name: String
        var body = Data("fixture".utf8)
        var mode: UInt32 = 0o100644
        var claimedSize: UInt32?
        var localName: String?
    }

    static func main() throws {
        func u16(_ n: UInt16) -> Data { Data([UInt8(n & 255), UInt8((n >> 8) & 255)]) }
        func u32(_ n: UInt32) -> Data { u16(UInt16(n & 65535)) + u16(UInt16(n >> 16)) }
        func archive(_ entries: [Entry]) -> Data {
            var data = Data(), directory = Data()
            for entry in entries {
                let offset = UInt32(data.count), name = Data(entry.name.utf8), localName = Data((entry.localName ?? entry.name).utf8)
                let length = UInt32(entry.body.count), claimed = entry.claimedSize ?? length
                data.append(u32(0x04034b50)); data.append(u16(20)); data.append(u16(0)); data.append(u16(0))
                data.append(u16(0)); data.append(u16(0)); data.append(u32(0)); data.append(u32(length)); data.append(u32(claimed))
                data.append(u16(UInt16(localName.count))); data.append(u16(0)); data.append(localName); data.append(entry.body)
                directory.append(u32(0x02014b50)); directory.append(u16(0x0314)); directory.append(u16(20))
                directory.append(u16(0)); directory.append(u16(0)); directory.append(u16(0)); directory.append(u16(0))
                directory.append(u32(0)); directory.append(u32(length)); directory.append(u32(claimed))
                directory.append(u16(UInt16(name.count))); directory.append(u16(0)); directory.append(u16(0))
                directory.append(u16(0)); directory.append(u16(0)); directory.append(u32(entry.mode << 16)); directory.append(u32(offset)); directory.append(name)
            }
            let offset = UInt32(data.count)
            data.append(directory)
            data.append(u32(0x06054b50)); data.append(u16(0)); data.append(u16(0))
            data.append(u16(UInt16(entries.count))); data.append(u16(UInt16(entries.count)))
            data.append(u32(UInt32(directory.count))); data.append(u32(offset)); data.append(u16(0))
            return data
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Widget.framework.zip")
        func check(_ entries: [Entry], valid: Bool, limit: UInt64 = FrameworkArchiveValidator.sizeLimit) throws {
            try archive(entries).write(to: file)
            let result = try? FrameworkArchiveValidator.validate(file, maxExpandedBytes: limit)
            precondition((result != nil) == valid, "Unexpected validation result for \(entries.map(\.name))")
        }
        try check([Entry(name: "Widget.framework/Widget")], valid: true)
        try check([Entry(name: "Widget.framework/Widget"), Entry(name: "Widget.framework/Info.plist")], valid: true)
        try check([Entry(name: "Widget.framework/Widget")], valid: false, limit: 1)
        try check([Entry(name: "Widget.framework/../escape")], valid: false)
        try check([Entry(name: "/Widget.framework/Widget")], valid: false)
        try check([Entry(name: "Widget.framework/Widget", mode: 0o120777)], valid: false)
        try check([Entry(name: "Widget.framework/Widget"), Entry(name: "widget.framework/widget")], valid: false)
        try check([Entry(name: "Widget.framework/Widget"), Entry(name: "Other.framework/Other")], valid: false)
        try check([Entry(name: "Widget.framework/Widget", claimedSize: UInt32.max)], valid: false)
        try check([Entry(name: "Widget.framework/Widget", localName: "Evil.framework/Widget")], valid: false)
        try Data("not a zip".utf8).write(to: file)
        precondition((try? FrameworkArchiveValidator.validate(file)) == nil)

        // Test a normal archive produced by the system zip utility as well as
        // hand-built adversarial fixtures (including standard ZIP extra fields).
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/zip") {
            let framework = folder.appendingPathComponent("Real.framework", isDirectory: true)
            try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: false)
            try Data("fixture".utf8).write(to: framework.appendingPathComponent("Real"))
            let real = folder.appendingPathComponent("Real.framework.zip")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.currentDirectoryURL = folder
            process.arguments = ["-qr", real.path, "Real.framework"]
            try process.run(); process.waitUntilExit()
            precondition(process.terminationStatus == 0)
            let validated = try FrameworkArchiveValidator.validate(real)
            precondition(validated == "Real.framework")
        }
        print("Framework ZIP path, size, symlink, ZIP64 and ambiguity checks PASS")
    }
}
