import XCTest
@testable import SayoSign

final class RecommendedSourcesTests: XCTestCase {
    func testCatalogContainsBothProjectsRecommendationsWithoutDuplicates() throws {
        let items = RecommendedSources.all
        XCTAssertEqual(items.count, 17)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        for item in items {
            let url = try XCTUnwrap(URL(string: item.url))
            XCTAssertEqual(url.scheme, "https")
            XCTAssertNotNil(url.host)
            XCTAssertNil(url.user)
            XCTAssertNil(url.password)
            XCTAssertFalse(item.name.isEmpty)
        }
        XCTAssertTrue(items.contains { $0.url == "https://source.ryuksign.com/" })
        XCTAssertTrue(items.contains { $0.url == "https://linkpass888.github.io/Sideload/source.json" })
        XCTAssertTrue(items.contains { $0.name == "LiveContainer" })
        XCTAssertTrue(items.contains { $0.name == "SideStore Community" })
    }

    func testSubscribedOriginsMatchCaseDefaultPortAndRootSlash() {
        let identity = RecommendedSources.identity
        XCTAssertEqual(identity("https://alt.getutm.app"), identity(" HTTPS://ALT.GETUTM.APP:443/#apps "))
        XCTAssertEqual(identity("http://example.org"), identity("http://EXAMPLE.ORG:80/"))
        XCTAssertNotEqual(identity("http://example.org"), identity("https://example.org"))
        XCTAssertNotEqual(identity("https://example.org:8443"), identity("https://example.org"))
    }

    func testIdentityPreservesDistinctSourcePathsAndQueries() {
        let identity = RecommendedSources.identity
        let url = "https://example.org/Apps.json?channel=beta&token=a%2Bb"
        XCTAssertEqual(identity(url), url)
        XCTAssertNotEqual(identity(url), identity("https://example.org/Apps.json?channel=stable&token=a%2Bb"))
        XCTAssertNotEqual(identity(url), identity("https://example.org/apps.json?channel=beta&token=a%2Bb"))
        XCTAssertNotEqual(identity("https://example.org/repo"), identity("https://example.org/repo/"))
    }
}
