import Foundation

/// A public GitHub repository is a source only when the URL names the repository
/// itself (optionally /releases). Individual files and release URLs remain normal sources.
struct GitHubSource {
    let owner: String
    let repository: String

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com",
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 2 || (parts.count == 3 && parts[2] == "releases"),
              parts[0...1].allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil }) else { return nil }
        owner = parts[0]
        repository = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        guard !repository.isEmpty else { return nil }
    }

    var endpoint: URL { URL(string: "https://api.github.com/repos/\(owner)/\(repository)/releases?per_page=100")! }

    func fetch(url: URL, id: UUID) async throws -> RepoSource {
        var request = RepoParser.sourceRequest(endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SayoError("GitHub HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        return try parse(data, url: url, id: id)
    }

    func parse(_ data: Data, url: URL, id: UUID) throws -> RepoSource {
        let releases = try JSONDecoder().decode([GitHubHistory.Release].self, from: data)
        var entries: [SourceRelease] = []
        for release in releases where !release.draft && !release.prerelease {
            let assets = release.assets.filter { $0.name.lowercased().hasSuffix(".ipa") }
            guard !assets.isEmpty else { continue }
            // Do not silently pick the wrong app when a release contains multiple IPAs.
            if assets.count != 1 {
                if entries.isEmpty { throw SayoError(L("GitHub release contains multiple IPA files; use a normal repository source instead.")) }
                continue
            }
            let asset = assets[0]
            guard let download = URL(string: asset.browser_download_url), download.scheme?.lowercased() == "https",
                  download.host?.lowercased() == "github.com", download.user == nil, download.password == nil,
                  download.pathComponents.count >= 6,
                  download.pathComponents[1].caseInsensitiveCompare(owner) == .orderedSame,
                  download.pathComponents[2].caseInsensitiveCompare(repository) == .orderedSame,
                  download.pathComponents[3...4].elementsEqual(["releases", "download"]),
                  !release.tag_name.isEmpty else { continue }
            var item = SourceRelease(version: release.tag_name, date: release.published_at ?? "", size: asset.size, downloadURL: download.absoluteString)
            item.parseNotes(release.body ?? "", base: url)
            entries.append(item)
        }
        guard let current = entries.first else { throw SayoError(L("No stable GitHub releases with an IPA were found.")) }
        let app = RepoApp(sourceID: id, name: repository, bundleID: "", developer: owner, subtitle: "GitHub Releases",
                          description: current.notes, iconURL: "", version: current.version, date: current.date,
                          downloadURL: current.downloadURL, size: current.size, tint: nil, screenshots: [], releases: entries)
        return RepoSource(id: id, url: url.absoluteString, name: owner + "/" + repository, iconURL: nil, lastRefresh: Date(), apps: [app])
    }
}
