# Signing settings after an update

When a repository download replaces an imported app with the same bundle ID and a
strictly newer numeric version, SayoSign records the matching signing history if
history recording is enabled. First imports, same-version replacements, downgrades,
uncomparable versions and file imports are not treated as repository updates.

Opening the updated app's signing screen restores the saved configuration and shows
a toast. It does not automatically open preflight or start signing. The user can
inspect or reset the settings and open preflight manually. Batch signing skips apps
with a pending update marker; successful individual signing clears the marker.

Explicit version, build, minimum iOS, extension profile selections and the
install-after-signing preference are retained. Empty overrides continue to use the new
IPA's metadata. Run-inside mode is disabled and the previous final Bundle ID
snapshot is discarded. If install-after-signing was enabled, installation is
requested after a successful user-initiated signing.

Saved resources and entitlements content are checked on restore; changed main
profiles are flagged, and App Groups are rechecked. The signing engine validates
certificate, profiles, extension plan, entitlements and identity again. Apple ID
profiles can only be fully validated during signing. Preflight is available to
inspect the new package but does not guarantee runtime compatibility.
