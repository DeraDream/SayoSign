# Plugin sets and inspection

In the signing screen, select plugins and choose **Plugin sets → Save selected plugins
as a set**. Applying a set replaces the current selection with exactly the referenced
assets. All assets are resolved and validated before changing the selection; a missing
file leaves the existing draft untouched. A saved set protects its referenced files
from deletion through the plugin library and storage manager. Delete a set to release
its references; deleting a set never deletes plugin files. Unreadable set data is
preserved and disables asset deletion rather than risking loss.

The plugin library and signing preflight inspect Mach-O architectures and declared
load commands. They can flag multiple selected versions of a named package and
potentially missing dependencies. These checks are informational: library names can
be supplied by the host app or runtime, and a matching name does not guarantee a
successful load.

For DEB files, inspection reads only the control archive, never extracts package files,
and enforces compressed, decompressed and metadata size limits. Uncompressed and
gzip control archives are supported; other control compression formats remain marked
as unverified. Declared package architecture and dependencies do not prove anything
about the embedded binaries or actual runtime compatibility.
