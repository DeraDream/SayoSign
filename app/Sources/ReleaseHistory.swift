import SwiftUI

struct SourceRelease: Codable, Hashable, Identifiable {
    var version: String
    var date: String
    var size: Int64
    var downloadURL: String
    var notes = ""
    var pictures: [String] = []
    var id: String { version + "|" + downloadURL }

    static func webURL(_ raw: String, base: URL) -> String? {
        guard !raw.isEmpty, let url = URL(string: raw, relativeTo: base)?.absoluteURL,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url.absoluteString
    }

    static func images(_ object: [String: Any], base: URL) -> [String] {
        var result: [String] = []
        for key in ["screenshotURLs", "screenshots", "images"] {
            let value = object[key]
            let list = value as? [Any] ?? (value as? [String: [Any]])?["iphone"] ?? []
            for item in list {
                let path = item as? String ?? RepoParser.str(item as? [String: Any] ?? [:], ["imageURL", "url"])
                if let url = webURL(path, base: base), !result.contains(url) { result.append(url) }
            }
        }
        return result
    }

    static func entry(_ object: [String: Any], base: URL) -> Self? {
        let version = RepoParser.str(object, ["version", "Version"])
        guard !version.isEmpty,
              let url = webURL(RepoParser.str(object, ["downloadURL", "down", "download", "url", "link"]), base: base)
        else { return nil }
        var release = Self(version: version, date: RepoParser.str(object, ["date", "versionDate"]),
                           size: RepoParser.int(object, ["size"]), downloadURL: url, pictures: images(object, base: base))
        release.parseNotes(RepoParser.str(object, ["localizedDescription", "versionDescription", "description", "releaseNotes"]), base: base)
        return release
    }

    private static let imagePattern = try! NSRegularExpression(
        pattern: #"!\[[^\]]*\]\(\s*<?([^\s)>]+)>?(?:\s+["'][^"']*["'])?\s*\)|<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["'][^>]*>|(?:^|\s)(https://github\.com/user-attachments/assets/[\da-f-]+)(?=\s|$)"#,
        options: [.caseInsensitive])

    mutating func parseNotes(_ body: String, base: URL) {
        let range = NSRange(body.startIndex..., in: body)
        for match in Self.imagePattern.matches(in: body, range: range) {
            for i in 1..<match.numberOfRanges {
                guard let r = Range(match.range(at: i), in: body),
                      let link = Self.webURL(String(body[r]).replacingOccurrences(of: "&amp;", with: "&"), base: base)
                else { continue }
                if !pictures.contains(link) { pictures.append(link) }
            }
        }
        notes = Self.imagePattern.stringByReplacingMatches(in: body, range: range, withTemplate: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor static func merged(_ app: RepoApp, github: [Self]) -> [Self] {
        var result: [Self] = []
        var indices: [String: Int] = [:]
        let current = Self(version: app.version, date: app.date, size: app.size, downloadURL: app.downloadURL)
        for item in [current] + (app.releases ?? []) + github where !item.version.isEmpty {
            let key = SourceAction.versionKey(item.version)
            if let index = indices[key] {
                if result[index].notes.isEmpty { result[index].notes = item.notes }
                if result[index].date.isEmpty { result[index].date = item.date }
                if result[index].size == 0 { result[index].size = item.size }
                for image in item.pictures where !result[index].pictures.contains(image) { result[index].pictures.append(image) }
            } else {
                indices[key] = result.count
                result.append(item)
            }
        }
        return result
    }
}

struct GitHubHistory {
    let endpoint: URL
    let filename: String

    init?(_ download: String) {
        guard let url = URL(string: download), url.host?.lowercased() == "github.com" else { return nil }
        let path = url.pathComponents
        guard path.count >= 6, path[3] == "releases",
              path[4] == "download" || (path[4] == "latest" && path[5] == "download"),
              path[1...2].allSatisfy({ $0 != "." && $0 != ".." && $0.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil }),
              let api = URL(string: "https://api.github.com/repos/\(path[1])/\(path[2])/releases")
        else { return nil }
        endpoint = api
        filename = url.lastPathComponent
    }

    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int64
            let browser_download_url: String
        }
        let tag_name: String
        let published_at: String?
        let body: String?
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    func convert(_ release: Release) -> SourceRelease? {
        guard !release.draft, !release.prerelease else { return nil }
        let ipas = release.assets.filter { $0.name.lowercased().hasSuffix(".ipa") }
        guard let asset = ipas.first(where: { $0.name == filename }) ?? (ipas.count == 1 ? ipas.first : nil),
              let url = URL(string: asset.browser_download_url), url.scheme == "https",
              GitHubHistory(asset.browser_download_url)?.endpoint.absoluteString.lowercased() == endpoint.absoluteString.lowercased()
        else { return nil }
        var version = release.tag_name
        if ["v", "V"].contains(version.first), version.dropFirst().first?.isNumber == true { version.removeFirst() }
        var item = SourceRelease(version: version, date: release.published_at ?? "", size: asset.size, downloadURL: asset.browser_download_url)
        item.parseNotes(release.body ?? "", base: url)
        return item
    }

    private static let cache: NSCache<NSURL, CachedPage> = {
        let cache = NSCache<NSURL, CachedPage>()
        cache.countLimit = 24
        return cache
    }()

    private final class CachedPage {
        let records: [Release]
        let more: Bool
        let expires = Date().addingTimeInterval(300)
        init(records: [Release], more: Bool) { self.records = records; self.more = more }
    }

    struct Page {
        let releases: [SourceRelease]
        let more: Bool
    }

    func page(_ number: Int) async throws -> Page {
        var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "per_page", value: "30"), URLQueryItem(name: "page", value: String(number))]
        guard let url = parts.url else { throw URLError(.badURL) }
        if let cached = Self.cache.object(forKey: url as NSURL), cached.expires > Date() {
            return Page(releases: cached.records.compactMap(convert), more: cached.more)
        }
        var request = URLRequest(url: url, timeoutInterval: 16)
        request.setValue("SayoSign", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
        let records = try JSONDecoder().decode([Release].self, from: data)
        let more = http.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true
        Self.cache.setObject(CachedPage(records: records, more: more), forKey: url as NSURL)
        return Page(releases: records.compactMap(convert), more: more)
    }
}

struct ReleaseHistory: View {
    let app: RepoApp
    @State private var entries: [SourceRelease] = []
    @State private var expanded = false
    @State private var loading = false
    @State private var failed = false
    @State private var more = false
    @State private var page = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if entries.count > 1 || entries.first.map({ !$0.notes.isEmpty || !$0.pictures.isEmpty }) == true || more {
                HStack {
                    SectionLabel(title: L("Version history"))
                    Spacer()
                    if entries.count > 3 {
                        Button(L(expanded ? "Show less" : "All")) { expanded.toggle() }
                            .font(SayoType.captionStrong).foregroundColor(Theme.lilac)
                    }
                }
                LazyVStack(spacing: 10) {
                    ForEach(entries.prefix(expanded ? entries.count : 3)) { release in
                        ReleaseCard(app: app, release: release)
                    }
                }
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity)
            } else if failed || (more && (expanded || entries.count <= 3)) {
                Button(failed ? "GitHub · " + L("Retry") : L("Load more")) { Task { await fetch() } }
                    .font(SayoType.captionStrong).foregroundColor(Theme.lilac)
            }
        }
        .task(id: app.id) {
            if page == 1 {
                entries = SourceRelease.merged(app, github: [])
                await fetch()
            }
        }
    }

    private func fetch() async {
        guard !loading, let git = GitHubHistory(app.downloadURL) else { return }
        loading = true
        defer { loading = false }
        do {
            let next = try await git.page(page)
            try Task.checkCancellation()
            entries = SourceRelease.merged(app, github: (page == 1 ? [] : entries) + next.releases)
            page += 1
            more = next.more
            failed = false
        } catch { failed = !Task.isCancelled }
    }
}

private struct ReleaseCard: View {
    let app: RepoApp
    let release: SourceRelease
    @State private var expanded = false
    @State private var truncated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(release.version).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary)
                        if release.version == app.version { Pill(text: L("Latest")) }
                    }
                    Text([String(release.date.prefix(10)), release.size > 0 ? formatSize(release.size) : ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(SayoType.micro).foregroundColor(Theme.textTertiary)
                }
                Spacer()
                SourceDownloadButton(app: app.selecting(release), history: true)
                    .frame(width: 116, height: 50)
            }
            if !release.notes.isEmpty {
                let note = Text(verbatim: release.notes).font(SayoType.caption).foregroundColor(Theme.textSecondary)
                note.lineLimit(expanded ? nil : 3).fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { visible in
                        note.fixedSize(horizontal: false, vertical: true).hidden()
                            .background(GeometryReader { full in
                                Color.clear.onAppear { truncated = full.size.height > visible.size.height + 1 }
                            })
                    })
                if truncated || expanded {
                    Button(L(expanded ? "Show less" : "Show more")) { expanded.toggle() }
                        .font(SayoType.captionStrong).foregroundColor(Theme.lilac)
                }
            }
            if !release.pictures.isEmpty { ScreenshotStrip(images: release.pictures, height: 104) }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading).sayoSurface()
    }
}
