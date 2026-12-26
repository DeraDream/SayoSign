# Plugin sets and inspection

In the signing screen, choose **Select plugins** to search and select multiple
plugins or package versions. Selecting a different version requires confirmation.
Close the picker with Cancel to discard its changes; Done validates and applies them.
Choose **Save selected plugins as a set** to save the current selection. In the picker,
open the Plugin sets tab to preview the exact file list before applying a set, which
replaces the current selection. All assets are resolved and validated before changing
the selection; a missing file leaves the existing draft untouched. A saved set protects its referenced files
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
