import XCTest
@testable import SayoSign

@MainActor
final class UpdateSigningPolicyTests: XCTestCase {
    private func app(_ version: String, bundleID: String = "dev.example.app") -> LibraryApp {
        LibraryApp(id: UUID(), name: "Example", bundleID: bundleID, version: version, build: "1", minOS: "15.0", size: 10,
                   added: Date(), source: "test", appFolder: "Example.app", hasPlugins: false, encrypted: false)
    }

    func testOnlyRepositoryUpdatesWithMatchingHistoryOfferReview() throws {
        let old = app("1.0"), replacement = app("2.0")
        let record = SigningRecord(name: "Example", originalID: old.bundleID, version: "1.0", config: SigningConfiguration())
        let review = try XCTUnwrap(UpdateSigningPolicy.review(existing: old, replacement: replacement, repository: true, historyMode: 1, record: record))
        XCTAssertEqual(review.previousVersion, "1.0")
        XCTAssertEqual(review.historyID, record.id)
        XCTAssertNotNil(UpdateSigningPolicy.review(existing: old, replacement: replacement, repository: true, historyMode: 0, record: record))
        XCTAssertNil(UpdateSigningPolicy.review(existing: old, replacement: replacement, repository: false, historyMode: 1, record: record))
        XCTAssertNil(UpdateSigningPolicy.review(existing: old, replacement: replacement, repository: true, historyMode: 2, record: record))
        XCTAssertNil(UpdateSigningPolicy.review(existing: nil, replacement: replacement, repository: true, historyMode: 1, record: record))
        XCTAssertNil(UpdateSigningPolicy.review(existing: old, replacement: app("2.0", bundleID: "dev.other"), repository: true, historyMode: 1, record: record))
        XCTAssertNil(UpdateSigningPolicy.review(existing: old, replacement: app("1.0"), repository: true, historyMode: 1, record: record))
        XCTAssertNil(UpdateSigningPolicy.review(existing: old, replacement: app("0.9"), repository: true, historyMode: 1, record: record))
        XCTAssertNil(UpdateSigningPolicy.review(existing: old, replacement: app("2.0-beta"), repository: true, historyMode: 1, record: record))
        XCTAssertNil(UpdateSigningPolicy.review(existing: old, replacement: replacement, repository: true, historyMode: 1, record: nil))
    }

    func testReusePreservesExplicitSettingsForUpdatedApp() {
        var old = SigningConfiguration()
        old.name = "Custom name"; old.bundleID = "dev.example.custom"; old.version = "1.2"; old.build = "55"; old.minIOS = "14.0"
        old.plugins = ["Tweaks/example.dylib"]; old.entitlements = "SigningAssets/id/extra.plist"
        old.profileContent = Data([1, 2, 3]); old.groups = ["group.example"]
        old.finalBundleID = "old.identifier"; old.extensionProfiles = ["old.extension": "old.profile"]
        old.install = true; old.inside = true
        let result = UpdateSigningPolicy.configuration(old)
        XCTAssertEqual(result.name, old.name)
        XCTAssertEqual(result.bundleID, old.bundleID)
        XCTAssertEqual(result.plugins, old.plugins)
        XCTAssertEqual(result.entitlements, old.entitlements)
        XCTAssertEqual(result.profileContent, old.profileContent)
        XCTAssertEqual(result.groups, old.groups)
        XCTAssertEqual(result.version, old.version)
        XCTAssertEqual(result.build, old.build)
        XCTAssertEqual(result.minIOS, old.minIOS)
        XCTAssertNil(result.finalBundleID)
        XCTAssertEqual(result.extensionProfiles, old.extensionProfiles)
        XCTAssertTrue(result.install)
        XCTAssertFalse(result.inside)
        XCTAssertEqual(old.version, "1.2", "The saved historical configuration must not be mutated")
    }

    func testReviewSurvivesPersistenceAndOlderLibraryDataStillDecodes() throws {
        var item = app("2.0")
        item.updateSigningReview = UpdateSigningReview(previousVersion: "1.0", historyID: UUID())
        let encoded = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(LibraryApp.self, from: encoded).updateSigningReview, item.updateSigningReview)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "updateSigningReview")
        let legacy = try JSONDecoder().decode(LibraryApp.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(legacy.updateSigningReview)
    }
}
