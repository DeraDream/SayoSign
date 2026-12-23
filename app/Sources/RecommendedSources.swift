import Foundation

struct RecommendedSource: Identifiable, Hashable {
    let name: String
    let url: String

    var id: String { RecommendedSources.identity(url) }
}

/// Union of the built-in recommendations in RyukSign (f6f94b5) and
/// PPSign (09be8a6), not their broader, remotely maintained repos.json lists.
/// These are suggestions only: nothing is fetched or subscribed automatically.
enum RecommendedSources {
    static let all: [RecommendedSource] = [
        .init(name: "RyukSign", url: "https://raw.githubusercontent.com/faroukbmiled/RyukSign/refs/heads/main/app-repo.json"),
        .init(name: "RyukSign Source", url: "https://source.ryuksign.com/"),
        .init(name: "Yuki’s Source", url: "https://linkpass888.github.io/Sideload/source.json"),
        .init(name: "Feather", url: "https://raw.githubusercontent.com/claration/Feather/refs/heads/main/app-repo.json"),
        .init(name: "Aidoku", url: "https://raw.githubusercontent.com/Aidoku/Aidoku/altstore/apps.json"),
        .init(name: "Flycast", url: "https://github.com/chachillie/Flycast-iOS/raw/main/flycast-ios.json"),
        .init(name: "iTorrent", url: "https://xitrix.github.io/iTorrent/AltStore.json"),
        .init(name: "OatmealDome", url: "https://altstore.oatmealdome.me/"),
        .init(name: "LiveContainer", url: "https://raw.githubusercontent.com/LiveContainer/LiveContainer/refs/heads/main/apps.json"),
        .init(name: "PokeMMO", url: "https://pokemmo.com/altstore"),
        .init(name: "Provenance", url: "https://provenance-emu.com/apps.json"),
        .init(name: "SideStore Community", url: "https://community-apps.sidestore.io/sidecommunity.json"),
        .init(name: "UTM", url: "https://alt.getutm.app"),
        .init(name: "Navic", url: "https://raw.githubusercontent.com/paigely/Navic/refs/heads/master/app-repo.json"),
        .init(name: "StikDebug", url: "https://stikdebug.xyz/index.json"),
        .init(name: "Manic EMU", url: "https://apps.manicemu.site/altstore"),
        .init(name: "Crystall1ne", url: "https://alt.crystall1ne.dev")
    ]

    /// Compare origin spelling without discarding meaningful paths or query parameters.
    /// The stored subscription URL itself is never rewritten.
    static func identity(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: text), parts.host != nil else { return text }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) {
            parts.port = nil
        }
        if parts.percentEncodedPath == "/" { parts.percentEncodedPath = "" }
        parts.fragment = nil
        return parts.string ?? text
    }
}
