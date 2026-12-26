import Foundation

/// Update detection only proposes a review; it never signs or authorizes an app.
enum UpdateSigningPolicy {
    @MainActor
    static func review(existing: LibraryApp?, replacement: LibraryApp, repository: Bool,
                       historyMode: Int, record: SigningRecord?) -> UpdateSigningReview? {
        guard repository, historyMode != 2, let existing, let record,
              !existing.bundleID.isEmpty,
              existing.bundleID.caseInsensitiveCompare(replacement.bundleID) == .orderedSame,
              record.originalID?.caseInsensitiveCompare(existing.bundleID) == .orderedSame,
              SourceAction.resolve(local: existing.version, remote: replacement.version) == .update else { return nil }
        return UpdateSigningReview(previousVersion: existing.version, historyID: record.id)
    }

    /// Carry the user's intent, not metadata or authorizations tied to the old IPA.
    /// All remaining identity, certificate and entitlement checks still run.
    static func configuration(_ original: SigningConfiguration) -> SigningConfiguration {
        var result = original
        result.version = ""
        result.build = ""
        result.minIOS = ""
        result.finalBundleID = nil
        result.extensionProfiles = nil
        result.install = false
        result.inside = false
        return result
    }
}
