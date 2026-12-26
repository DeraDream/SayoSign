# Wireless transfer

## Entry points

- Library → **+ → Wireless transfer**.
- Settings → **Manage → Wireless transfer**.
- Both open the same full-screen page and share one service. Closing the page does
  not stop it. A Library banner opens the page again or stops the service.

The service is off on launch and is never started by merely opening the page.
Enable it, connect the computer to the same Wi-Fi, and enter the displayed address
in a browser. Authenticate with the six-digit code shown on the phone. Each start
rotates the code and invalidates previous browser sessions. The QR contains only
that address, not the access code.

## Scope and limits

- Wi-Fi IPv4 (`en0`) only. No cellular, VPN listener, WebDAV, arbitrary filesystem browser,
  certificate export, or automatic signing/installation.
- IPA, DEB and DYLIB, at most 4 GiB per file; the browser queues at most 20 pending files.
  A single iOS framework can also be uploaded as `Name.framework.zip` (up to 512 MiB).
  The ZIP must contain one top-level framework matching the archive filename, with no symlinks,
  path traversal, ZIP64 or ambiguous names. Expanded content is capped at 512 MiB (or less
  when disk space is limited) and validated before extraction. The framework executable
  must be a readable Mach-O. Existing stored plugin assets are not replaced.
- Authenticated browsers can see imported app metadata and download allowlisted
  signed IPAs. The catalog is refreshed when the app library changes. No certificates,
  pairing records or arbitrary paths are exposed.
- One upload/import at a time; other clients receive a busy response.
- Raw upload bytes stream in 64 KiB chunks to a generated staging directory.
  The decoded filename is validated as a single path component before use.
- IPA import uses the existing unzip/library commit path, with strict metadata
  validation; DEB, DYLIB and validated framework archives are copied to the plugin asset library. A successful HTTP upload means **importing**, not **imported**.
  Browser polling only shows success after the library commit succeeds.
- Keep SayoSign in the foreground. iOS background time is finite; no silent audio
  or claim of unlimited background execution is used. Wi-Fi/address changes and
  background expiration stop the service and require an explicit restart.
- Stop interrupts incomplete uploads and removes their staging directories. A
  file already handed to the importer is allowed to finish. Startup cleanup
  removes abandoned staging directories from the previous process.
- Recent transfer metadata is memory-only, bounded to 50 entries, and cleared by
  app termination. Incomplete transfers do not resume after restart.
- New UI text is localized for English and Simplified/Traditional Chinese. Other
  app languages use the existing English fallback. The browser supports English
  and Chinese without fetching external assets.

## Network boundary

The service uses **unencrypted HTTP**, not HTTPS. The access code limits who can
use the service but does not encrypt files or credentials against a network
observer. Use a trusted network. It is separate from the loopback OTA installer.

It binds only to the selected Wi-Fi IPv4 address, rejects unexpected Host/Origin
values, does not enable CORS, requires a custom header on POSTs, and uses an
HttpOnly/SameSite=Strict session cookie. Login is limited to ten attempts per
minute, with at most four idle-expiring sessions. Requests have bounded headers,
explicit lengths, connection limits and idle timeouts; unsupported chunked and
ambiguous request framing is rejected. No arbitrary file paths are served.

## Tests

Foundation-only parser/access tests on a machine with Swift:

```sh
swiftc app/Sources/WirelessHTTP.swift tests/WirelessHTTPTest.swift \
  -o /tmp/sayosign-wireless-http-test
/tmp/sayosign-wireless-http-test
```

Browser-controller tests (mock transport, no real upload/signing):

```sh
npm install --prefix /tmp/sayosign-web-tests jsdom
NODE_PATH=/tmp/sayosign-web-tests/node_modules node tests/wireless_web_test.cjs
```

An XCUITest checks that both entry points open and close the same off-by-default interface.
Device testing is still required for Network.framework and local-network privacy:

1. Open both entry points without enabling: no address or access code is shown.
2. Enable on Wi-Fi; verify the real bound address and Local Network permission.
3. From a computer on the same LAN, try an incorrect code, then the correct code.
4. Send a real IPA. Both ends must distinguish upload, import and final success.
5. Send a renamed invalid ZIP as `.ipa`: report import failure, keep the library intact.
6. Close and reopen the phone page during transfer; it must remain active.
7. Stop during an upload: confirm first, interrupt it and remove the partial file.
8. Stop during import: allow the existing import to finish without deleting its input.
9. Change Wi-Fi / expire background time: show a stopped state; restarting rotates credentials.
10. Use a second browser during an active transfer: reject competing uploads cleanly.
11. Verify a large IPA does not produce upload-size-proportional memory growth.
12. Re-test normal OTA installation: its loopback listener and sessions are independent.
