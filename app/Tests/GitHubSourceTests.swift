import XCTest
@testable import SayoSign

final class GitHubSourceTests: XCTestCase {
    private let repository = URL(string: "https://github.com/Owner/Example")!
    private let releases = #"""
    [
      {"tag_name":"v2.0","published_at":"2026-01-02T00:00:00Z","body":"New release","draft":false,"prerelease":false,
       "assets":[{"name":"Example.ipa","size":100,"browser_download_url":"https://github.com/Owner/Example/releases/download/v2.0/Example.ipa"}]},
      {"tag_name":"v1.0","published_at":"2025-01-01T00:00:00Z","body":"Old","draft":false,"prerelease":false,
       "assets":[{"name":"Example.ipa","size":90,"browser_download_url":"https://github.com/Owner/Example/releases/download/v1.0/Example.ipa"}]},
      {"tag_name":"v3-beta","draft":false,"prerelease":true,"assets":[]}
    ]
    """#

    func testOnlyRepositoryURLsAreRecognized() {
        XCTAssertNotNil(GitHubSource(repository))
        XCTAssertNotNil(GitHubSource(URL(string: "https://github.com/Owner/Example/releases")!))
        XCTAssertNil(GitHubSource(URL(string: "https://github.com/Owner/Example/releases/download/v1/a.ipa")!))
        XCTAssertNil(GitHubSource(URL(string: "https://github.com.evil.test/Owner/Example")!))
        XCTAssertNil(GitHubSource(URL(string: "https://github.com/Owner/Example?x=1")!))
    }

    func testStableReleasesAndNoInventedBundleID() throws {
        let parser = try XCTUnwrap(GitHubSource(repository))
        let id = UUID()
        let source = try parser.parse(Data(releases.utf8), url: repository, id: id)
        let app = try XCTUnwrap(source.apps.first)
        XCTAssertEqual(source.id, id)
        XCTAssertEqual(app.bundleID, "")
        XCTAssertEqual(app.version, "v2.0")
        XCTAssertEqual(app.releases?.count, 2)
        XCTAssertEqual(app.description, "New release")
    }

    func testRejectsAmbiguousOrUntrustedAssets() throws {
        let parser = try XCTUnwrap(GitHubSource(repository))
        let multi = releases.replacingOccurrences(of: "{\"name\":\"Example.ipa\",\"size\":100,\"browser_download_url\":\"https://github.com/Owner/Example/releases/download/v2.0/Example.ipa\"}", with: "{\"name\":\"a.ipa\",\"size\":1,\"browser_download_url\":\"https://github.com/Owner/Example/releases/download/v2.0/a.ipa\"},{\"name\":\"b.ipa\",\"size\":1,\"browser_download_url\":\"https://github.com/Owner/Example/releases/download/v2.0/b.ipa\"}")
        XCTAssertThrowsError(try parser.parse(Data(multi.utf8), url: repository, id: UUID()))
        let bad = releases.replacingOccurrences(of: "https://github.com/Owner/Example/", with: "https://evil.test/Owner/Example/")
        XCTAssertThrowsError(try parser.parse(Data(bad.utf8), url: repository, id: UUID()))
    }
}
