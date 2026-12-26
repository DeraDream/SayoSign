import Foundation

struct PluginChoice: Identifiable, Hashable {
    let id: String
    let package: String?
    let version: String
    let files: [URL]

    var title: String { package ?? files.first?.lastPathComponent ?? "" }
    var subtitle: String {
        package == nil ? (files.first?.pathExtension.uppercased() ?? "") :
            (version.isEmpty ? L("Unspecified version") : version)
    }
}

enum PluginSelectionLogic {
    static func choices(files: [URL], metadata: [String: PluginMetadata]) -> [PluginChoice] {
        var grouped: [String: (package: String, version: String, files: [URL])] = [:]
        var result: [PluginChoice] = []
        for file in files {
            let item = metadata[SigningAssets.key(file)]
            guard let package = item?.package, !package.isEmpty else {
                result.append(PluginChoice(id: "file:" + SigningAssets.key(file), package: nil, version: "", files: [file]))
                continue
            }
            let version = item?.version ?? ""
            let id = "package:" + Data(package.utf8).base64EncodedString() + ":" + Data(version.utf8).base64EncodedString()
            if grouped[id] == nil { grouped[id] = (package, version, []) }
            grouped[id]?.files.append(file)
        }
        for (id, group) in grouped {
            let files = group.files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            result.append(PluginChoice(id: id, package: group.package, version: group.version, files: files))
        }
        return result.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            if order != .orderedSame { return order == .orderedAscending }
            let versionOrder = $0.subtitle.localizedStandardCompare($1.subtitle)
            return versionOrder == .orderedSame ? $0.id < $1.id : versionOrder == .orderedAscending
        }
    }

    static func isSelected(_ choice: PluginChoice, in current: [URL]) -> Bool {
        !choice.files.isEmpty && choice.files.allSatisfy { current.contains($0) }
    }

    static func replacesVersion(_ choice: PluginChoice, current: [URL], metadata: [String: PluginMetadata]) -> Bool {
        guard let package = choice.package, !isSelected(choice, in: current) else { return false }
        return current.contains { file in
            guard let item = metadata[SigningAssets.key(file)], item.package == package else { return false }
            return item.version != choice.version
        }
    }

    static func toggle(_ choice: PluginChoice, current: [URL], metadata: [String: PluginMetadata]) throws -> [URL] {
        if isSelected(choice, in: current) { return current.filter { !choice.files.contains($0) } }
        var next = current
        if let package = choice.package {
            next.removeAll { file in
                guard let item = metadata[SigningAssets.key(file)], item.package == package else { return false }
                return item.version != choice.version
            }
        }
        for file in choice.files where !next.contains(file) { next.append(file) }
        guard Set(next.map { $0.lastPathComponent.lowercased() }).count == next.count else {
            throw SayoError(L("Plugins with the same filename cannot be selected together. Remove the conflicting file first."))
        }
        // Resolve all assets before changing the draft; no partial selection on failure.
        for file in next {
            guard SigningAssets.isPlugin(file), try SigningAssets.resolve(SigningAssets.key(file)).standardizedFileURL == file.standardizedFileURL else {
                throw SayoError(L("Invalid plugin"))
            }
        }
        return next
    }
}
