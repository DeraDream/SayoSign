# Reviewing signing settings after an update

When a repository download replaces an imported app with the same bundle ID and a
strictly newer numeric version, SayoSign checks whether that original app has a
saved signing history record. If history recording is disabled or no record is
available, no reuse prompt is created. First imports, same-version replacements,
downgrades, uncomparable versions and file imports are not treated as updates.

The pending review is persisted with the new library item. It is not an instruction
to sign or install. The user opens **Review** from the library and explicitly chooses
previous settings or defaults; cancelling returns to the library. Batch signing skips
apps with pending update reviews. A successful individual signing clears the marker;
if signing fails, the marker remains. Deleting the old signed app never causes a
newly imported app to be silently selected as its original.

When the user chooses previous settings, the old version, build, minimum iOS,
extension-specific profile selections and final Bundle ID snapshot are cleared.
Automatic installation and inside-app execution are switched off. The app identity,
certificate choice, plugins, extra entitlements and selected App Groups are reused
only through the existing validation path. The saved entitlements content snapshot
is checked, changed profiles are flagged, and groups are rechecked against the
current authorization. The signing engine validates the actual certificate and
profile, extension plan, final identity, and any explicit identity-risk confirmation
again. Apple ID profiles can only be validated fully during signing.

After the choice, read-only preflight checks open automatically. Plugin checks
report file presence and, where supported, architecture and declared dependency
counts; they do not guarantee runtime compatibility. For supported DEB control
archives, preflight reads declared package metadata and dependencies without extracting
files; embedded DEB binaries and actual runtime availability are not verified. The
user can inspect and change options before starting signing.
No app is automatically signed or installed.
