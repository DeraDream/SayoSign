<p align="center">
  <img src="docs/assets/icon.png" width="128" alt="SayoSign icon">
</p>

<h1 align="center">SayoSign</h1>

> [DeraDream/SayoSign](https://github.com/DeraDream/SayoSign) is a fork of [Asuka4scape-team/SayoSign](https://github.com/Asuka4scape-team/SayoSign), originally created by **murk**. DeraDream maintains this fork independently. Its releases and app updates come from this repository.

<p align="center">
  <b>A cute and very capable IPA signer that runs right on your iPhone.</b><br>
  Sign with a .p12 or a free Apple ID, inject tweaks with a home-made hooking engine, install offline.
</p>

<p align="center">
  <a href="https://github.com/DeraDream/SayoSign/actions"><img src="https://github.com/DeraDream/SayoSign/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <img src="https://img.shields.io/badge/iOS-15%2B-ff7e8a" alt="iOS 15+">
  <img src="https://img.shields.io/badge/license-GPL--3.0-f0566e" alt="GPL-3.0">
  <a href="README_RU.md"><img src="https://img.shields.io/badge/README-на%20русском-ffb3a7" alt="Russian"></a>
  <a href="README_ZH.md"><img src="https://img.shields.io/badge/README-简体中文-ffb3a7" alt="Chinese"></a>
</p>

---

## ✨ Features

- **On-device signing.** Its own signing engine is written from scratch in C: Mach-O (thin and fat), SHA-256 CodeDirectory, CMS signature, XML and DER entitlements, nested frameworks and extensions, `_CodeSignature/CodeResources`, and ZIP64 IPA packing. It has no OpenSSL and no zsign inside.
- **Certificates.** Import a `.p12` with its `.mobileprovision`, see the team, expiry, devices and entitlements, and check **revocation live with OCSP** against Apple.
- **Apple ID sign-in that works in 2026.** Use a free or paid developer account directly. SayoSign speaks GrandSlam (SRP-6a, 2FA by trusted device or SMS) and Apple Developer Services, and the **anisette v3** protocol with Mac-based servers, which Apple still accepts after its October 2026 crackdown (see below).
- **Tweak injection.** Accepts `.dylib`, `.deb` (gzip, xz, lzma or zstd, with its own zstd decoder) and `.framework`. Substrate, ElleKit, libhooker and substitute dependencies are rewired automatically.
- **SayoHook,** a home-made hooking framework, is shipped as `CydiaSubstrate.framework` and exports `MSHookMessageEx`, `MSHookFunction`, `MSFindSymbol`, `MSGetImageByName`, `LHHookFunctions`, `LBHookMessage` and `substitute_*`.
  - Objective-C hooks work everywhere.
  - C function hooks work on stock iOS by rebinding symbol pointers, and use real ARM64 inline trampolines with instruction relocation when JIT is available.
- **Offline installs.** A tiny HTTPS server on `localhost` and `itms-services` install the app. Trust comes from a certificate authority generated on your device; its private key never leaves the phone, so there are no leaked keys and no third-party servers.
- **Sources.** AltStore, SideStore, Feather and ESign repositories with search, screenshots and one-tap download.
- **App tweaks.** Change the name, bundle ID, version, icon and minimum iOS. You can also remove extensions, Watch apps or URL schemes, enable Files sharing, and add extra entitlements.
- **App Groups.** Read authorized groups from the `.mobileprovision`, choose which ones to include, add identifiers manually with format and authorization checks, and merge them into both XML and DER entitlements. Embedded extensions keep their own profiles and App Groups instead of inheriting the main app's choices.
- **Live updates.** Checks the official GitHub Releases API, compares the installed version with the latest stable release, shows the real changelog and publication date, caches results for offline use, and opens the release page or IPA download.
- **Reliable IPA import.** Uses the system Files picker with security-scoped copies for local and iCloud files, supports multiple selection, replaces duplicates by bundle ID, and reports invalid or unreadable archives clearly.
- **Signing experience.** Reports the engine's real stages and progress (Preparing IPA → Processing Application → Signing → Completing), shows success only after the engine finishes, offers retry on failure and respects Reduce Motion.
- **Interface.** A premium Liquid Glass layer over the "Ink & Ribbon" design: deep burgundy, plum and magenta, smoked-glass cards, illuminated borders, a floating four-item capsule tab bar, Light / Dark / System appearance, and 12 languages with full Arabic RTL: English, العربية, Français, Português, 简体中文, 繁體中文, Español, Deutsch, Русский, 日本語, Türkçe and Italiano.

## 🎨 Design

The 2026 interface redesign — visual system, motion, localization and app icon — is by [@abdulmajeedG](https://t.me/abdulmajeedG) on Telegram. SayoSign remains the original project by murk.

## 🧩 App Groups

App Groups (`com.apple.security.application-groups`) are shared containers that let an app and its extensions exchange data. SayoSign treats the provisioning profile as the only source of authorization:

- When a `.p12` and `.mobileprovision` are imported, the profile's `Entitlements` dictionary is parsed and its App Groups appear in the signing screen.
- Open the signing screen and use **App Groups** to include or exclude detected groups, or type a group manually. Identifiers must use the `group.com.example.shared` format.
- A manually typed group that is not listed in the profile is shown as **Not authorized** and blocks signing. SayoSign never invents a group or bypasses Apple's profile checks.
- The selected groups are merged into the main app's entitlements. Unrelated entitlements, the application identifier and keychain groups are preserved.
- The XML and DER entitlements are generated from the same dictionary so the final code signature is consistent.
- With an imported P12, Automatic and Keep prefer a matching profile for each `.appex`. Independently provisioned extensions keep their own groups. If a non-Safari app lacks matching profiles under an explicit App ID, Automatic retains the previous removal policy. Keep stops signing rather than silently removing extensions.
- For an app with a single Safari Web Extension and no separate matching profile, SayoSign can use the same explicit profile and signing App ID for both binaries. They keep distinct bundle IDs but share keychain access and the selected authorized groups. This does not grant the original app’s groups or guarantee iOS will accept installation.
- On the command line, pass `-g group.com.example.shared` (repeat `-g` for multiple groups). Without `-g`, the profile's existing App Groups are preserved.

**Limitations:** the profile must actually contain the group; free Apple ID profiles normally do not support App Groups. A structurally valid profile is not proof that Apple will authorize installation on a specific device — the profile, certificate, team and UDID still have to match.

## 🍎 Apple ID and anisette in 2026

Since mid-October 2026 Apple rejects anisette that does not match its client: data from **Android** libraries (`ani.sidestore.io`, `ani.sidestore.zip`, self-hosted `anisette-v3-server`) fails with `-80045`, HTTP `503` or `401`. SayoSign 1.1:

- implements the **anisette v3** protocol (provisioning over WebSocket, `/v3/get_headers`, identity kept in the Keychain) with a v1 fallback;
- sends the anisette server's own client info and user agent on every Apple request and takes endpoints from Apple's URL bag;
- defaults to Mac-based servers (`ani.iloader.app`, `mac-ani.jkcoxson.com`, `new.ani.sidestore.io`) and moves you off rejected ones automatically;
- shows the server's protocol, client info and device ID in **Settings → Anisette server → Check server**, and explains Apple's error codes.

Have a PC? **[SayoSign Desktop](https://github.com/murk-sus/SayoSign-Desktop)** runs an anisette server on your computer: scan its QR code with the iPhone camera and SayoSign sets it up.

## 🖥 Desktop app

Signing from Linux, Windows or macOS now lives in its own repository: **[SayoSign Desktop](https://github.com/murk-sus/SayoSign-Desktop)** (Sideloadly-style app with Apple ID, tweak injection and an anisette server). It uses the upstream signing engine as a submodule.

## 📲 Install

1. Download `SayoSign.ipa` from [Releases](https://github.com/DeraDream/SayoSign/releases) (or the latest CI build in [Actions](https://github.com/DeraDream/SayoSign/actions)).
2. Sign it once with whatever you have: another signer, Sideloadly, AltStore, or the `sayosign` CLI from this repo (see below).
3. Open SayoSign → **Settings → Local installer setup** and follow the three steps. You only do this once.

## 🛠 Command-line signer

The same engine builds as a desktop CLI (Linux or macOS, needs OpenSSL for p12 parsing):

```sh
make
./build/sayosign sign -k cert.p12 -p 1234 -m profile.mobileprovision -i app.ipa -o signed.ipa \
    -n "My App" -g group.com.example.shared -l tweak.deb -H build/CydiaSubstrate.framework
./build/sayosign ocsp -k cert.p12 -p 1234
```

## 🧱 Building

The repository is built entirely by GitHub Actions; no Mac is needed.

- `make && ./tests/run.sh` builds the core and runs its tests (zstd, ZIP64, .deb, SRP-6a, AES-GCM and PBKDF2 checked against reference implementations).
- The iOS Swift tests include profile App Group extraction, editor validation, and structural signing tests for a main app and an embedded extension. They run with a self-signed test identity; they do not claim installation on a real device.
- `xcodegen generate` then `xcodebuild …` builds the unsigned IPA (see `.github/workflows/build.yml`).

```
core/   C signing engine: Mach-O, CMS, ZIP, deb, zstd, X.509, OCSP, SRP, AES
hook/   SayoHook, the hooking framework shipped as CydiaSubstrate.framework
app/    SwiftUI app
cli/    desktop CLI around the core
docs/   website and AltStore source
```

## 🧾 AltStore source

Add `https://github.com/DeraDream/SayoSign/releases/latest/download/source.json` to AltStore, SideStore, Feather or SayoSign itself.

The first release of this fork with both `SayoSign.ipa` and `source.json` activates this URL. Each subsequent release built by the tag workflow updates it automatically.

## 🔍 See also

[IPALens](https://murk-sus.github.io/IPALens/) — check any IPA, .p12, profile or .deb in your browser: decrypted or not, UDID in profile, p12 ↔ profile match.

## 💖 Support

SayoSign is free and open source. If it saved you time, a tip keeps it going:

| Network | Address |
|---|---|
| USDT (TRC20) | `TCPD7jzSMtQ4zkoSxSbUZi6RFoVdKqv78w` |
| TON | `UQAVaWTuYuEF8A_qiVEcHnqhomp2UdYvW4fHxyhJVxFkQe1z` |
| BTC | `bc1qqvt25c9tzw2yfdpvf738gzzk4r5uyvkrrlz4z0` |
| ETH (ERC20) | `0xE7497CF78B691F84D2f1A2Dc30223BB53B3EF38D` |
| SOL | `DhcDnnqK23gwvkRRHtNd3TBXN9gHmT4V7LZrAPHgCR6n` |

Donation page with QR codes: **[murk-sus.github.io/donate](https://murk-sus.github.io/donate/)** · Telegram channel: [@jailbreak_IOS_and_tweaks](https://t.me/jailbreak_IOS_and_tweaks)

## ⚖️ Legal

SayoSign signs apps with **your own** certificates for **your own** devices. Do not use it to distribute pirated software. Not affiliated with Apple.

The name is a nod to Sayori. No artwork from *Doki Doki Literature Club* is used. The icon is made with [Twemoji](https://github.com/jdecked/twemoji) 🎀 ✒️ (CC-BY 4.0).

Licensed under **GPL-3.0**.
