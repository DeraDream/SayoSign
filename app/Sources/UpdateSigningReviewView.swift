import SwiftUI

/// Explicit choice after an update; this screen does not sign or install anything.
struct UpdateSigningReviewView: View {
    let app: LibraryApp
    let review: UpdateSigningReview
    let record: SigningRecord?
    let certificate: StoredCertificate?
    let reuse: () -> Void
    let fresh: () -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationView {
            List {
                Section(header: Text(L("Updated app"))) {
                    HStack { Text(app.name); Spacer(); Text(review.previousVersion + " → " + app.version) }
                    Text(app.bundleID).font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                }
                if let record {
                    Section(header: Text(L("Previous signing settings"))) {
                        if let version = record.version { HStack { Text(L("Previously signed version")); Spacer(); Text(version) } }
                        HStack { Text(L("Certificate")); Spacer(); Text(certificate?.nickname ?? L("Unavailable or not selected")) }
                        HStack { Text(L("Plugins")); Spacer(); Text(String(record.config.plugins.count)) }
                        HStack { Text(L("Extra entitlements")); Spacer(); Text(record.config.entitlements == nil ? L("None") : L("Included")) }
                        Text(L("The new app version, build, minimum iOS and extension profiles are not copied. Automatic install and run-inside mode are disabled."))
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Section {
                        Button(L("Use previous settings and review checks"), action: reuse)
                            .accessibilityIdentifier("updateReview.reuse")
                    }
                } else {
                    Text(L("The previous signing settings are unavailable or recording is disabled. You can continue with defaults."))
                        .font(.caption).foregroundColor(.secondary)
                }
                Section {
                    Button(L("Use default settings"), action: fresh)
                        .accessibilityIdentifier("updateReview.defaults")
                    Button(L("Return to library"), role: .cancel, action: cancel)
                        .accessibilityIdentifier("updateReview.cancel")
                }
                Text(L("No app is signed or installed automatically. Review the new version and its permissions before signing."))
                    .font(.caption).foregroundColor(.secondary)
            }
            .navigationTitle(L("Review updated app"))
            .navigationBarTitleDisplayMode(.inline)
        }.navigationViewStyle(.stack)
        .interactiveDismissDisabled(true)
    }
}
