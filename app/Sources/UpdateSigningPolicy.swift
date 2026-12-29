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

    /// Restore explicit settings for the update; all authorization checks still run.
    /// The previous output identity is informational, not an input to signing.
    static func configuration(_ original: SigningConfiguration) -> SigningConfiguration {
        var result = original
        result.finalBundleID = nil
        result.inside = false
        return result
    }
}
