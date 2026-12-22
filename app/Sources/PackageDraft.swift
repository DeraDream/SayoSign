import Foundation
import CoreFoundation

/// App-specific, in-memory edits. Never replay these paths or values on another import.
struct PackageDraft {
    struct Field: Equatable {
        enum Kind: String, CaseIterable {
            case text = "Text", integer = "Integer", real = "Decimal", boolean = "Boolean", removed = "Delete"
        }
        var kind: Kind = .text
        var text = ""
        var flag = false

        static func read(_ value: Any) -> Self? {
            if let text = value as? String { return Self(text: text) }
            guard let n = value as? NSNumber else { return nil }
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return Self(kind: .boolean, flag: n.boolValue) }
            let floating = ["f", "d"].contains(String(cString: n.objCType))
            return Self(kind: floating ? .real : .integer, text: n.stringValue)
        }

        func value() throws -> Any? {
            switch kind {
            case .removed: return nil
            case .text:
                guard !text.contains("\0") else { throw SayoError(L("Invalid property value")) }
                return text
            case .boolean: return flag
            case .integer:
                guard let n = Int64(text) else { throw SayoError(L("Invalid property value")) }
                return n
            case .real:
                guard let n = Double(text), n.isFinite else { throw SayoError(L("Invalid property value")) }
                return n
            }
        }
    }

    enum Resource { case replace(Data), remove }
    var properties: [String: Field] = [:]
    private(set) var resources: [String: Resource] = [:]
    var repairIcon = false
    var isEmpty: Bool { properties.isEmpty && resources.isEmpty && !repairIcon }

    struct Metadata {
        var name = "", identifier = "", version = "", build = "", minimumOS = ""
        var fileSharing = false, removeSchemes = false

        var isEmpty: Bool {
            !fileSharing && !removeSchemes && [name, identifier, version, build, minimumOS].allSatisfy {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }

        func apply(to info: inout [String: Any]) {
            for (key, value) in [("CFBundleName", name), ("CFBundleDisplayName", name),
                                 ("CFBundleIdentifier", identifier), ("CFBundleShortVersionString", version),
                                 ("CFBundleVersion", build), ("MinimumOSVersion", minimumOS)] {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { info[key] = trimmed }
            }
            if fileSharing {
                info["UIFileSharingEnabled"] = true
                info["LSSupportsOpeningDocumentsInPlace"] = true
            }
            if removeSchemes { info["CFBundleURLTypes"] = nil }
        }
    }

    private static let controlled: Set<String> = [
        "CFBundleExecutable", "CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName", "CFBundleVersion",
        "CFBundleShortVersionString", "CFBundlePackageType", "CFBundleURLTypes", "MinimumOSVersion",
        "UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace", "UISupportedDevices"
    ]

    static func editable(_ key: String, in info: [String: Any]) -> Bool {
        guard !key.isEmpty, key == key.trimmingCharacters(in: .whitespacesAndNewlines),
              key.rangeOfCharacter(from: .controlCharacters) == nil, !key.hasPrefix("CFBundleIcon"),
              !controlled.contains(where: { key == $0 || key.hasPrefix($0 + "~") || key.hasPrefix($0 + "-") })
        else { return false }
        return info[key].map { Field.read($0) != nil } ?? true
    }

    /// Resolve each existing component without following links in an imported bundle.
    static func item(_ path: String, in root: URL, directory: Bool = false) throws -> URL {
        let invalid = SayoError(L("Invalid resource path"))
        let fm = FileManager.default
        func type(_ url: URL) throws -> FileAttributeType? {
            try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        }
        guard try type(root) == .typeDirectory else { throw invalid }
        if directory && path.isEmpty { return root }
        let parts = path.components(separatedBy: "/")
        var current = root
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty, part != ".", part != "..", !part.contains("\\"), !part.contains("\0") else { throw invalid }
            current.appendPathComponent(part)
            let isFolder = directory || index < parts.count - 1
            guard try type(current) == (isFolder ? .typeDirectory : .typeRegular) else { throw invalid }
        }
        return current
    }

    static func info(in app: URL) throws -> [String: Any] {
        let path = try item("Info.plist", in: app)
        let data = try Data(contentsOf: path)
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw SayoError(L("This file is not a valid IPA")) }
        return info
    }

    private static let resourceExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "heic", "pdf", "txt", "strings", "stringsdict", "json",
        "csv", "mp3", "m4a", "wav", "mp4", "mov", "ttf", "otf"
    ]

    static func canChange(_ path: String, executable: String) -> Bool {
        let parts = path.lowercased().components(separatedBy: "/")
        let restricted = ["_codesignature", "frameworks", "plugins", "extensions", "watch", "appclips"]
        return path.lowercased() != executable.lowercased() &&
            !parts.contains { $0.hasPrefix(".") || restricted.contains($0) || $0.hasSuffix(".app") || $0.hasSuffix(".appex") || $0.hasSuffix(".framework") } &&
            resourceExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    static let maxReplacement = 8 * 1024 * 1024
    mutating func change(_ path: String, to value: Resource?) throws {
        if case let .replace(data) = value {
            var size = data.count
            for (other, edit) in resources where other != path {
                if case let .replace(bytes) = edit { size += bytes.count }
            }
            guard data.count <= Self.maxReplacement, size <= 32 * 1024 * 1024 else {
                throw SayoError(L("Replacement limit: 8 MB per file, 32 MB total."))
            }
        }
        resources[path] = value
    }

    /// Called on a disposable copy only. Revalidate against the copy even after UI validation.
    func apply(to app: URL, metadata: Metadata? = nil,
               updateIcon: ((inout [String: Any]) throws -> Void)? = nil) throws {
        guard !isEmpty || metadata != nil || updateIcon != nil else { return }
        var info = try Self.info(in: app)
        for (key, field) in properties {
            guard Self.editable(key, in: info) else { throw SayoError(L("This key is managed or read-only.")) }
            info[key] = try field.value()
        }
        let executable = info["CFBundleExecutable"] as? String ?? ""
        for (path, edit) in resources {
            guard Self.canChange(path, executable: executable) else { throw SayoError(L("Invalid resource path")) }
            let url = try Self.item(path, in: app)
            switch edit {
            case .remove: try FileManager.default.removeItem(at: url)
            case .replace(let bytes): try bytes.write(to: url, options: .atomic)
            }
        }
        metadata?.apply(to: &info)
        try updateIcon?(&info)
        if !properties.isEmpty || metadata?.isEmpty == false || updateIcon != nil {
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            try data.write(to: Self.item("Info.plist", in: app), options: .atomic)
        }
    }
}
