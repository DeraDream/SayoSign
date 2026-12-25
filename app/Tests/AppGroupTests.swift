import XCTest
import Security
@testable import SayoSign

// MARK: - Fixtures

private enum AppGroupFixture {
    static let team = "TESTTEAM01"

    static func profile(appID: String, groups: [String]?, cert: Data, name: String = "App Groups Test", capabilities: [String: Any] = [:]) -> Data {
        var entitlements: [String: Any] = [
            "application-identifier": appID,
            "com.apple.developer.team-identifier": team,
            "keychain-access-groups": ["\(team).*"],
            "get-task-allow": false
        ]
        if let groups {
            entitlements["com.apple.security.application-groups"] = groups
        }
        entitlements.merge(capabilities) { _, supplied in supplied }
        let plist: [String: Any] = [
            "Name": name,
            "TeamName": "SayoSign Test Team",
            "TeamIdentifier": [team],
            "ExpirationDate": Date(timeIntervalSinceNow: 365 * 24 * 3600),
            "CreationDate": Date(),
            "Platform": ["iOS"],
            "UUID": UUID().uuidString,
            "Entitlements": entitlements,
            "DeveloperCertificates": [cert]
        ]
        return try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    static func makeIdentity() throws -> Identity {
        // Unit tests run in an unsigned host, where the simulator keychain
        // rejects permanent items. An ephemeral RSA key is enough to exercise
        // the signing pipeline and needs no keychain entitlement.
        var error: Unmanaged<CFError>?
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw SayoError("Cannot create test RSA key: \(error?.takeRetainedValue().localizedDescription ?? "unknown")")
        }
        let pub = try XCTUnwrap(LocalCA.publicDER(key))
        let der = try XCTUnwrap(LocalCA.buildCert(serial: UInt64.random(in: 1...UInt64(UInt32.max)),
                                                  issuer: "SayoSign Test Team",
                                                  subject: "SayoSign Test Team",
                                                  days: 365, pub: pub, issuerPub: pub,
                                                  ca: false, dns: nil, ip: nil, signer: key))
        let details = try XCTUnwrap(SayoCore.certDetails(der))
        return Identity(key: key, certificate: der, details: details)
    }

    static func makeApp(mainProfile: Data, extensionProfile: Data, safari: Bool = false) throws -> URL {
        let fm = FileManager.default
        let host = try XCTUnwrap(Bundle.main.executableURL)
        let root = fm.temporaryDirectory.appendingPathComponent("appgroups-\(UUID().uuidString)", isDirectory: true)
        let app = root.appendingPathComponent("Payload/Test.app", isDirectory: true)
        let widget = app.appendingPathComponent("PlugIns/Widget.appex", isDirectory: true)
        try fm.createDirectory(at: widget, withIntermediateDirectories: true)

        try fm.copyItem(at: host, to: app.appendingPathComponent("Test"))
        try fm.copyItem(at: host, to: widget.appendingPathComponent("Widget"))

        let mainInfo: [String: Any] = [
            "CFBundleIdentifier": "com.sayosign.appgroups.fixture",
            "CFBundleExecutable": "Test",
            "CFBundleName": "App Groups Fixture",
            "CFBundleDisplayName": "App Groups Fixture",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "CFBundlePackageType": "APPL",
            "MinimumOSVersion": "15.0"
        ]
        let widgetInfo: [String: Any] = [
            "CFBundleIdentifier": "com.sayosign.appgroups.fixture.widget",
            "CFBundleExecutable": "Widget",
            "CFBundleName": "Widget",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "CFBundlePackageType": "XPC!",
            "MinimumOSVersion": "15.0",
            "NSExtension": ["NSExtensionPointIdentifier": safari ? "com.apple.Safari.web-extension" : "com.apple.widgetkit-extension"]
        ]
        try PropertyListSerialization.data(fromPropertyList: mainInfo, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        try PropertyListSerialization.data(fromPropertyList: widgetInfo, format: .xml, options: 0)
            .write(to: widget.appendingPathComponent("Info.plist"))
        try extensionProfile.write(to: widget.appendingPathComponent("embedded.mobileprovision"))
        return app
    }

    struct SignedEntitlements {
        let xml: [String: Any]
        let der: Data?
    }

    static func entitlements(in binary: URL) throws -> SignedEntitlements {
        let data = try Data(contentsOf: binary)
        func u32(_ offset: Int) throws -> UInt32 {
            guard offset >= 0, offset + 4 <= data.count else {
                throw SayoError("Invalid Mach-O offset \(offset)")
            }
            return UInt32(data[offset]) | UInt32(data[offset + 1]) << 8
                | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
        }
        // Mach-O headers/load commands are little-endian, but every field
        // inside the code-signing SuperBlob is big-endian as defined by Apple.
        func be32(_ offset: Int) throws -> UInt32 {
            guard offset >= 0, offset + 4 <= data.count else {
                throw SayoError("Invalid code signature offset \(offset)")
            }
            return UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16
                | UInt32(data[offset + 2]) << 8 | UInt32(data[offset + 3])
        }

        let magic = try u32(0)
        guard magic == 0xfeedfacf else {
            throw SayoError("Test executable is not a 64-bit Mach-O (magic \(String(magic, radix: 16)))")
        }
        let ncmds = Int(try u32(16))
        var cursor = 32
        var signatureOffset = -1
        for _ in 0..<ncmds {
            let cmd = try u32(cursor)
            let size = Int(try u32(cursor + 4))
            guard size >= 8 else { throw SayoError("Invalid Mach-O load command") }
            if cmd == 0x1d {
                signatureOffset = Int(try u32(cursor + 8))
            }
            cursor += size
        }
        guard signatureOffset >= 0 else { throw SayoError("No code signature load command") }
        guard try be32(signatureOffset) == 0xfade0cc0 else {
            throw SayoError("Invalid code signature SuperBlob")
        }
        let count = Int(try be32(signatureOffset + 8))
        var xmlData: Data?
        var derData: Data?
        for index in 0..<count {
            let entry = signatureOffset + 12 + index * 8
            let offset = signatureOffset + Int(try be32(entry + 4))
            let length = Int(try be32(offset + 4))
            guard length >= 8, offset + length <= data.count else {
                throw SayoError("Invalid code signature blob")
            }
            let blobMagic = try be32(offset)
            if blobMagic == 0xfade7171 {
                xmlData = data.subdata(in: (offset + 8)..<(offset + length))
            } else if blobMagic == 0xfade7172 {
                derData = data.subdata(in: (offset + 8)..<(offset + length))
            }
        }
        let xml = try XCTUnwrap(xmlData, "Signed executable has no entitlements blob")
        let plist = try PropertyListSerialization.propertyList(from: xml, options: [], format: nil)
        let dictionary = try XCTUnwrap(plist as? [String: Any])
        return SignedEntitlements(xml: dictionary, der: derData)
    }
}

// MARK: - Profile parsing

final class AppGroupProfileTests: XCTestCase {
    func testProfileExtractionAndCMSWrapper() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let groups = ["group.com.sayosign.main", "group.com.sayosign.secondary"]
        let profile = AppGroupFixture.profile(appID: "\(AppGroupFixture.team).*", groups: groups,
                                              cert: identity.certificate)

        let details = try XCTUnwrap(SayoCore.profileDetails(profile))
        XCTAssertEqual(details.authorizedAppGroups, groups)

        // The real .mobileprovision is CMS-wrapped. The parser must find the
        // embedded plist even when arbitrary bytes surround it.
        var wrapped = Data("CMS-DUMMY-DATA".utf8)
        wrapped.append(profile)
        wrapped.append(Data("CMS-DUMMY-TRAILER".utf8))
        XCTAssertEqual(SayoCore.profileDetails(wrapped)?.authorizedAppGroups, groups)
    }

    func testLegacyProfileWithoutAppGroupsStillDecodes() throws {
        let now = Date().timeIntervalSinceReferenceDate
        let legacy: [String: Any] = [
            "name": "Legacy profile",
            "teamName": "Legacy team",
            "teamID": "TESTTEAM01",
            "appID": "TESTTEAM01.*",
            "expiration": now + 86400,
            "creation": now,
            "devices": [],
            "allDevices": false,
            "getTaskAllow": false,
            "entitlementKeys": ["application-identifier"]
        ]
        let data = try JSONSerialization.data(withJSONObject: legacy)
        let profile = try JSONDecoder().decode(ProfileDetails.self, from: data)
        XCTAssertTrue(profile.authorizedAppGroups.isEmpty)
    }

    func testProfileWithoutAppGroupsAndMalformedProfile() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let profile = AppGroupFixture.profile(appID: "\(AppGroupFixture.team).*", groups: nil,
                                              cert: identity.certificate)
        let details = try XCTUnwrap(SayoCore.profileDetails(profile))
        XCTAssertTrue(details.authorizedAppGroups.isEmpty)
        XCTAssertNil(SayoCore.profileDetails(Data("not a provisioning profile".utf8)))
    }
}

// MARK: - Editor model

final class AppGroupEditorTests: XCTestCase {
    func testAuthorizedGroupsAreSelectedAndDeduplicated() {
        var model = AppGroupsModel(authorized: ["group.com.sayosign.a", "group.com.sayosign.a", "group.com.sayosign.b"])
        XCTAssertEqual(model.entries.count, 2)
        XCTAssertEqual(model.requested, ["group.com.sayosign.a", "group.com.sayosign.b"])
        XCTAssertEqual(model.authorizedCount, 2)

        model.toggle("group.com.sayosign.a")
        XCTAssertEqual(model.requested, ["group.com.sayosign.b"])
    }

    func testAddingAuthorizedGroupAndRejectingDuplicates() {
        var model = AppGroupsModel(authorized: ["group.com.sayosign.authorized"])
        model.remove("group.com.sayosign.authorized")
        XCTAssertNil(model.add("group.com.sayosign.authorized"), "A removed authorized group can be added back")
        XCTAssertEqual(model.entries.count, 1)
        XCTAssertEqual(model.add("group.com.sayosign.authorized"), .duplicate)

        XCTAssertEqual(model.add("group.com.sayosign.manual"), .unauthorized)
        XCTAssertEqual(model.entries.first(where: { $0.identifier == "group.com.sayosign.manual" })?.authorized, false)
        XCTAssertEqual(model.add("group.com.sayosign.manual"), .duplicate)
        XCTAssertEqual(model.add("not-a-group"), .invalidFormat)
    }

    func testUnauthorizedAndInvalidGroupsAreNotRequested() {
        var model = AppGroupsModel(authorized: ["group.com.sayosign.authorized"])
        XCTAssertEqual(model.add("group.com.sayosign.unauthorized"), .unauthorized)
        XCTAssertTrue(model.hasUnauthorized)
        XCTAssertEqual(model.requested, ["group.com.sayosign.authorized"])

        let before = model.entries.count
        XCTAssertEqual(model.add("not-a-group"), .invalidFormat)
        XCTAssertEqual(model.add("group."), .invalidFormat)
        XCTAssertEqual(model.add("group.com..bad"), .invalidFormat)
        XCTAssertEqual(model.add("group.com bad"), .invalidFormat)
        XCTAssertEqual(model.entries.count, before)
    }

    func testRemovingGroups() {
        var model = AppGroupsModel(authorized: ["group.com.sayosign.a", "group.com.sayosign.b"])
        model.remove("group.com.sayosign.a")
        XCTAssertEqual(model.requested, ["group.com.sayosign.b"])
        XCTAssertFalse(model.entries.contains { $0.identifier == "group.com.sayosign.a" })
    }
}

// MARK: - Signing pipeline

final class AppGroupSigningTests: XCTestCase {
    private let hostID = "com.sayosign.appgroups.fixture"

    func testAutomaticAndPreserveWithExplicitProfileAndRemoveWithWildcard() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let ext = AppGroupFixture.profile(appID: "TESTTEAM01.\(hostID).widget", groups: ["group.widget"], cert: identity.certificate)
        for mode in [AppExtensionMode.automatic, .remove, .preserve] {
            let pattern = mode == .remove ? "*" : hostID
            let main = AppGroupFixture.profile(appID: "TESTTEAM01.\(pattern)", groups: nil, cert: identity.certificate,
                                               capabilities: ["host-only": true])
            let app = try AppGroupFixture.makeApp(mainProfile: main, extensionProfile: ext)
            defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }
            var options = SayoCore.SignOptions()
            options.extensions.mode = mode
            let extra = app.deletingLastPathComponent().appendingPathComponent("extra.plist")
            try PropertyListSerialization.data(fromPropertyList: ["host-only": true], format: .xml, options: 0).write(to: extra)
            options.entitlements = extra
            try SayoCore.signApp(app: app, profile: main, identity: identity, options: options) { _, _ in }
            let widget = app.appendingPathComponent("PlugIns/Widget.appex")
            XCTAssertEqual(FileManager.default.fileExists(atPath: widget.path), mode != .remove)
            if mode != .remove {
                let ents = try AppGroupFixture.entitlements(in: widget.appendingPathComponent("Widget"))
                XCTAssertEqual(ents.xml["com.apple.security.application-groups"] as? [String], ["group.widget"])
                XCTAssertNil(ents.xml["host-only"])
                XCTAssertEqual(try Data(contentsOf: widget.appendingPathComponent("embedded.mobileprovision")), ext)
            }
        }
    }

    func testSafariExtensionSharesExplicitP12IdentityWithoutLosingBundleID() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let appID = "TESTTEAM01.dev.distribution"
        let profile = AppGroupFixture.profile(appID: appID, groups: ["group.allowed", "group.off"], cert: identity.certificate)
        for mode in [AppExtensionMode.automatic, .preserve] {
            let app = try AppGroupFixture.makeApp(mainProfile: profile, extensionProfile: Data(), safari: true)
            defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }
            let plugin = app.appendingPathComponent("PlugIns/Widget.appex")
            let manifest = plugin.appendingPathComponent("manifest.json")
            let resource = Data(#"{"manifest_version":3}"#.utf8)
            try resource.write(to: manifest)
            try FileManager.default.removeItem(at: plugin.appendingPathComponent("embedded.mobileprovision"))
            var options = SayoCore.SignOptions()
            options.bundleID = mode == .automatic ? hostID : "dev.distribution"
            options.extensions.mode = mode
            options.manageAppGroups = true
            options.appGroups = ["group.allowed"]
            if mode == .automatic {
                XCTAssertThrowsError(try SayoCore.signApp(app: app, profile: profile, identity: identity, options: options) { _, _ in }) {
                    XCTAssertTrue($0.localizedDescription.contains("Identity confirmation required"))
                }
            }
            try SayoCore.signApp(app: app, profile: profile, identity: identity, options: options,
                                 identityRiskConfirmed: mode == .automatic) { _, _ in }
            let item = try XCTUnwrap(ExtensionSigning.scan(app).first)
            XCTAssertTrue(item.safariWebExtension)
            XCTAssertEqual(item.id, options.bundleID + ".widget")
            XCTAssertEqual(try Data(contentsOf: manifest), resource)
            for (bundle, exe) in [(app, "Test"), (plugin, "Widget")] {
                XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent("embedded.mobileprovision")), profile)
                let ents = try AppGroupFixture.entitlements(in: bundle.appendingPathComponent(exe))
                XCTAssertEqual(ents.xml["application-identifier"] as? String, appID)
                XCTAssertEqual(ents.xml["keychain-access-groups"] as? [String], [appID])
                XCTAssertEqual(ents.xml["com.apple.security.application-groups"] as? [String], ["group.allowed"])
                XCTAssertNotNil(ents.der?.range(of: Data(appID.utf8)))
            }
        }
    }

    func testSafariProfilePreferenceAndFailureProtection() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let main = AppGroupFixture.profile(appID: "TESTTEAM01." + hostID, groups: nil, cert: identity.certificate)
        let ext = AppGroupFixture.profile(appID: "TESTTEAM01." + hostID + ".widget", groups: nil, cert: identity.certificate)
        let app = try AppGroupFixture.makeApp(mainProfile: main, extensionProfile: ext, safari: true)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }
        var options = ExtensionSigning(mode: .preserve)
        func prepare(_ requested: String = "", certificate: Data? = nil) throws -> ExtensionSigning.Item {
            let items = try options.prepare(app: app, requested: requested, profile: main, certificate: certificate ?? identity.certificate)
            return try XCTUnwrap(items.first)
        }
        let match = try prepare()
        XCTAssertFalse(match.sharesHostIdentity)
        XCTAssertEqual(match.profile?.data, ext)
        XCTAssertThrowsError(try prepare("unrelated.app"))
        XCTAssertThrowsError(try prepare(certificate: Data()))
        options.revoked = true
        XCTAssertThrowsError(try prepare())
        options.revoked = false
        options.appleID = true
        XCTAssertThrowsError(try prepare())
        options.appleID = false
        options.selected[hostID + ".widget"] = "missing.mobileprovision"
        XCTAssertThrowsError(try prepare())
        XCTAssertEqual(try Data(contentsOf: match.url.appendingPathComponent("embedded.mobileprovision")), ext)

        let source = app.deletingLastPathComponent().appendingPathComponent("same.mobileprovision")
        try main.write(to: source)
        let manual = try SigningAssets.store(source)
        defer { try? FileManager.default.removeItem(at: manual.deletingLastPathComponent()) }
        options.selected[hostID + ".widget"] = SigningAssets.key(manual)
        XCTAssertTrue(try prepare().sharesHostIdentity)
    }

    func testAutomaticDoesNotShareExplicitProfileWithUnmatchedWidget() throws {
        let identity = try AppGroupFixture.makeIdentity()
        for pattern in [hostID, "dev.distribution"] {
            let main = AppGroupFixture.profile(appID: "TESTTEAM01." + pattern, groups: nil, cert: identity.certificate)
            let app = try AppGroupFixture.makeApp(mainProfile: main, extensionProfile: Data())
            defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }
            var options = SayoCore.SignOptions()
            options.bundleID = hostID
            options.extensions.mode = .preserve
            XCTAssertThrowsError(try SayoCore.signApp(app: app, profile: main, identity: identity, options: options) { _, _ in })
            XCTAssertEqual(try ExtensionSigning.scan(app).map(\.id), [hostID + ".widget"])
            options.extensions.mode = .automatic
            try SayoCore.signApp(app: app, profile: main, identity: identity, options: options,
                                 identityRiskConfirmed: pattern != hostID) { _, _ in }
            XCTAssertTrue(try ExtensionSigning.scan(app).isEmpty)
        }
    }

    func testExtensionMatchesRenamedIDAndManualSelectionIsBinding() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let main = AppGroupFixture.profile(appID: "TESTTEAM01.dev.renamed", groups: nil, cert: identity.certificate)
        let old = AppGroupFixture.profile(appID: "TESTTEAM01.\(hostID).widget", groups: nil, cert: identity.certificate)
        let valid = AppGroupFixture.profile(appID: "TESTTEAM01.dev.renamed.widget", groups: nil, cert: identity.certificate)
        let app = try AppGroupFixture.makeApp(mainProfile: main, extensionProfile: old)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }
        let candidate = app.deletingLastPathComponent().appendingPathComponent("Widget.mobileprovision")
        try valid.write(to: candidate)
        let embedded = app.appendingPathComponent("PlugIns/Widget.appex/embedded.mobileprovision")
        let manual = try SigningAssets.store(embedded)
        defer { try? FileManager.default.removeItem(at: manual.deletingLastPathComponent()) }
        var options = SayoCore.SignOptions()
        options.extensions.mode = .preserve
        options.extensions.certificateProfiles = [candidate]
        options.extensions.selected[hostID + ".widget"] = SigningAssets.key(manual)
        XCTAssertThrowsError(try SayoCore.signApp(app: app, profile: main, identity: identity, options: options) { _, _ in }) {
            XCTAssertTrue($0.localizedDescription.contains("dev.renamed.widget"))
        }
        XCTAssertEqual(try Data(contentsOf: embedded), old)
        options.extensions.selected = [:]
        try SayoCore.signApp(app: app, profile: main, identity: identity, options: options) { _, _ in }
        XCTAssertEqual(try Data(contentsOf: embedded), valid)
        let ents = try AppGroupFixture.entitlements(in: app.appendingPathComponent("PlugIns/Widget.appex/Widget"))
        XCTAssertEqual(ents.xml["application-identifier"] as? String, "TESTTEAM01.dev.renamed.widget")
    }

    func testMultipleExtensionsAreCheckedBeforeAnyProfileIsReplaced() throws {
        let identity = try AppGroupFixture.makeIdentity()
        func profile(_ suffix: String) -> Data {
            AppGroupFixture.profile(appID: "TESTTEAM01.\(hostID)\(suffix)", groups: nil, cert: identity.certificate)
        }
        let main = profile("")
        let app = try AppGroupFixture.makeApp(mainProfile: main, extensionProfile: main)
        let root = app.deletingLastPathComponent().deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }
        let widget = app.appendingPathComponent("PlugIns/Widget.appex")
        let share = app.appendingPathComponent("Extensions/Share.appex")
        let fm = FileManager.default
        try fm.createDirectory(at: share.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: widget, to: share)
        let info = ["CFBundleIdentifier": hostID + ".share", "CFBundleExecutable": "Widget"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            .write(to: share.appendingPathComponent("Info.plist"))
        let file = "embedded.mobileprovision"
        try fm.removeItem(at: widget.appendingPathComponent(file))
        let source = root.appendingPathComponent("Share.mobileprovision")
        let shareData = profile(".share")
        try shareData.write(to: source)
        let saved = try SigningAssets.store(source)
        defer { try? fm.removeItem(at: saved.deletingLastPathComponent()) }
        var options = SayoCore.SignOptions()
        options.extensions.mode = .preserve
        options.extensions.selected[hostID + ".share"] = SigningAssets.key(saved)
        XCTAssertThrowsError(try SayoCore.signApp(app: app, profile: main, identity: identity, options: options) { _, _ in }) {
            XCTAssertTrue($0 is ExtensionSigning.Failure)
            XCTAssertTrue($0.localizedDescription.contains(self.hostID + ".widget"))
        }
        XCTAssertEqual(try Data(contentsOf: share.appendingPathComponent(file)), main)
        XCTAssertFalse(fm.fileExists(atPath: widget.appendingPathComponent(file).path))
        try profile(".widget").write(to: widget.appendingPathComponent(file))
        try SayoCore.signApp(app: app, profile: main, identity: identity, options: options) { _, _ in }
        XCTAssertEqual(try Data(contentsOf: share.appendingPathComponent(file)), shareData)
    }

    func testPreserveUsesAuthorizedWildcardButDoesNotProvisionAppleIDExtensions() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let main = AppGroupFixture.profile(appID: "TESTTEAM01.com.sayosign.*", groups: nil, cert: identity.certificate)
        let app = try AppGroupFixture.makeApp(mainProfile: main, extensionProfile: Data())
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }
        var options = SayoCore.SignOptions()
        options.extensions = ExtensionSigning(mode: .preserve, appleID: true)
        XCTAssertThrowsError(try SayoCore.signApp(app: app, profile: main, identity: identity, options: options) { _, _ in })
        options.extensions.appleID = false
        options.bundleID = "copy"
        try SayoCore.signApp(app: app, profile: main, identity: identity, options: options) { _, _ in }
        let ents = try AppGroupFixture.entitlements(in: app.appendingPathComponent("PlugIns/Widget.appex/Widget"))
        XCTAssertEqual(ents.xml["application-identifier"] as? String, "TESTTEAM01.com.sayosign.copy.widget")
    }

    func testNoExtensionsBypassPreservationAndAppleIDRestrictions() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let main = AppGroupFixture.profile(appID: "TESTTEAM01.*", groups: nil, cert: identity.certificate)
        for id in ["", "dev.renamed"] {
            let app = try AppGroupFixture.makeApp(mainProfile: main, extensionProfile: main)
            defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }
            try FileManager.default.removeItem(at: app.appendingPathComponent("PlugIns"))
            var options = SayoCore.SignOptions()
            options.bundleID = id
            options.extensions = ExtensionSigning(mode: .preserve, appleID: true)
            try SayoCore.signApp(app: app, profile: main, identity: identity, options: options) { _, _ in }
            let ents = try AppGroupFixture.entitlements(in: app.appendingPathComponent("Test"))
            XCTAssertEqual(ents.xml["application-identifier"] as? String, "TESTTEAM01." + (id.isEmpty ? hostID : id))
        }
    }

    func testExtensionProfileRejectsWrongCertificateTeamAndWildcardPrefix() throws {
        let der = Data([1, 2, 3])
        let data = AppGroupFixture.profile(appID: "TESTTEAM01.com.example.*", groups: nil, cert: der)
        let profile = try XCTUnwrap(ExtensionSigning.Profile(data))
        let id = "com.example.app.widget"
        XCTAssertNil(profile.issue(for: id, team: "TESTTEAM01", certificate: der, device: ""))
        XCTAssertNotNil(profile.issue(for: "com.example2.app.widget", team: "TESTTEAM01", certificate: der, device: ""))
        XCTAssertNotNil(profile.issue(for: id, team: "OTHER", certificate: der, device: ""))
        XCTAssertNotNil(profile.issue(for: id, team: "TESTTEAM01", certificate: Data(), device: ""))
        var plist = try XCTUnwrap(SayoCore.profilePlist(data))
        func revised() throws -> ExtensionSigning.Profile {
            let bytes = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            return try XCTUnwrap(ExtensionSigning.Profile(bytes))
        }
        plist["ProvisionedDevices"] = ["ABC"]
        XCTAssertNotNil(try revised().issue(for: id, team: "TESTTEAM01", certificate: der, device: "XYZ"))
        XCTAssertNil(try revised().issue(for: id, team: "TESTTEAM01", certificate: der, device: "abc"))
        plist["ExpirationDate"] = Date(timeIntervalSince1970: 1)
        XCTAssertNotNil(try revised().issue(for: id, team: "TESTTEAM01", certificate: der, device: ""))
    }

    func testSignsMainAppAndExtensionWithTheirOwnAppGroups() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let mainProfile = AppGroupFixture.profile(
            appID: "\(AppGroupFixture.team).*",
            groups: ["group.com.sayosign.main", "group.com.sayosign.shared"],
            cert: identity.certificate,
            name: "Main profile"
        )
        let extensionProfile = AppGroupFixture.profile(
            appID: "\(AppGroupFixture.team).com.sayosign.appgroups.fixture.widget",
            groups: ["group.com.sayosign.widget"],
            cert: identity.certificate,
            name: "Widget profile"
        )
        let app = try AppGroupFixture.makeApp(mainProfile: mainProfile, extensionProfile: extensionProfile)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }

        var options = SayoCore.SignOptions()
        options.manageAppGroups = true
        // Duplicate deliberately: the engine must keep a single entry.
        options.appGroups = ["group.com.sayosign.main", "group.com.sayosign.main"]
        try SayoCore.signApp(app: app, profile: mainProfile, identity: identity, options: options) { _, _ in }

        let main = try AppGroupFixture.entitlements(in: app.appendingPathComponent("Test"))
        let widget = try AppGroupFixture.entitlements(
            in: app.appendingPathComponent("PlugIns/Widget.appex/Widget")
        )

        XCTAssertEqual(main.xml["com.apple.security.application-groups"] as? [String],
                       ["group.com.sayosign.main"])
        XCTAssertEqual(main.xml["application-identifier"] as? String,
                       "TESTTEAM01.com.sayosign.appgroups.fixture")
        XCTAssertEqual(main.xml["com.apple.developer.team-identifier"] as? String, "TESTTEAM01")
        XCTAssertEqual(main.xml["keychain-access-groups"] as? [String],
                       ["TESTTEAM01.com.sayosign.appgroups.fixture"])
        XCTAssertEqual(main.xml["get-task-allow"] as? Bool, false)

        XCTAssertEqual(widget.xml["com.apple.security.application-groups"] as? [String],
                       ["group.com.sayosign.widget"])
        XCTAssertEqual(widget.xml["application-identifier"] as? String,
                       "TESTTEAM01.com.sayosign.appgroups.fixture.widget")
        XCTAssertFalse((widget.xml["com.apple.security.application-groups"] as? [String] ?? [])
            .contains("group.com.sayosign.main"),
                       "The main App Groups must not be copied into an extension")

        XCTAssertNotNil(main.der?.range(of: Data("group.com.sayosign.main".utf8)))
        XCTAssertNotNil(main.der?.range(of: Data("keychain-access-groups".utf8)))
        XCTAssertNotNil(widget.der?.range(of: Data("group.com.sayosign.widget".utf8)))
        XCTAssertNil(widget.der?.range(of: Data("group.com.sayosign.main".utf8)))

        let preservedWidget = try Data(contentsOf: app.appendingPathComponent("PlugIns/Widget.appex/embedded.mobileprovision"))
        XCTAssertEqual(preservedWidget, extensionProfile, "The extension's own profile must be preserved")
        let installedMain = try Data(contentsOf: app.appendingPathComponent("embedded.mobileprovision"))
        XCTAssertEqual(installedMain, mainProfile)
    }

    func testRejectsUnauthorizedAppGroupBeforeSigning() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let mainProfile = AppGroupFixture.profile(
            appID: "\(AppGroupFixture.team).*",
            groups: ["group.com.sayosign.main"],
            cert: identity.certificate
        )
        let extensionProfile = AppGroupFixture.profile(
            appID: "\(AppGroupFixture.team).com.sayosign.appgroups.fixture.widget",
            groups: ["group.com.sayosign.widget"],
            cert: identity.certificate
        )
        let app = try AppGroupFixture.makeApp(mainProfile: mainProfile, extensionProfile: extensionProfile)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }

        var options = SayoCore.SignOptions()
        options.manageAppGroups = true
        options.appGroups = ["group.com.sayosign.unauthorized"]

        XCTAssertThrowsError(try SayoCore.signApp(app: app, profile: mainProfile, identity: identity, options: options) { _, _ in }) { error in
            XCTAssertTrue(error.localizedDescription.lowercased().contains("not authorized"),
                          "Expected an authorization error, got: \(error.localizedDescription)")
        }
    }

    func testProfileWithoutAppGroupsSignsWithoutAnAppGroupsKey() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let mainProfile = AppGroupFixture.profile(
            appID: "\(AppGroupFixture.team).*",
            groups: nil,
            cert: identity.certificate
        )
        let extensionProfile = AppGroupFixture.profile(
            appID: "\(AppGroupFixture.team).com.sayosign.appgroups.fixture.widget",
            groups: ["group.com.sayosign.widget"],
            cert: identity.certificate
        )
        let app = try AppGroupFixture.makeApp(mainProfile: mainProfile, extensionProfile: extensionProfile)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }

        try SayoCore.signApp(app: app, profile: mainProfile, identity: identity, options: SayoCore.SignOptions()) { _, _ in }

        let main = try AppGroupFixture.entitlements(in: app.appendingPathComponent("Test"))
        XCTAssertNil(main.xml["com.apple.security.application-groups"])
        let widget = try AppGroupFixture.entitlements(in: app.appendingPathComponent("PlugIns/Widget.appex/Widget"))
        XCTAssertEqual(widget.xml["com.apple.security.application-groups"] as? [String],
                       ["group.com.sayosign.widget"])
    }

    func testWildcardUsesProfilePrefixAndRestoresExecutableMode() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let profile = AppGroupFixture.profile(appID: "LEGACY1234.*", groups: nil, cert: identity.certificate)
        let app = try AppGroupFixture.makeApp(mainProfile: profile, extensionProfile: profile)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }
        let binary = app.appendingPathComponent("Test")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: binary.path)
        var options = SayoCore.SignOptions()
        options.extensions.mode = .remove
        try SayoCore.signApp(app: app, profile: profile, identity: identity, options: options) { _, _ in }
        let main = try AppGroupFixture.entitlements(in: binary)
        XCTAssertEqual(main.xml["application-identifier"] as? String, "LEGACY1234.com.sayosign.appgroups.fixture")
        XCTAssertEqual(main.xml["com.apple.developer.team-identifier"] as? String, AppGroupFixture.team)
        let mode = try FileManager.default.attributesOfItem(atPath: binary.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o755)
    }

    func testExistingSigningPreservesProfileAppGroupsWhenNotManaged() throws {
        let identity = try AppGroupFixture.makeIdentity()
        let mainProfile = AppGroupFixture.profile(
            appID: "\(AppGroupFixture.team).*",
            groups: ["group.com.sayosign.main", "group.com.sayosign.shared"],
            cert: identity.certificate
        )
        let extensionProfile = AppGroupFixture.profile(
            appID: "\(AppGroupFixture.team).com.sayosign.appgroups.fixture.widget",
            groups: ["group.com.sayosign.widget"],
            cert: identity.certificate
        )
        let app = try AppGroupFixture.makeApp(mainProfile: mainProfile, extensionProfile: extensionProfile)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent().deletingLastPathComponent()) }

        try SayoCore.signApp(app: app, profile: mainProfile, identity: identity, options: SayoCore.SignOptions()) { _, _ in }

        let main = try AppGroupFixture.entitlements(in: app.appendingPathComponent("Test"))
        XCTAssertEqual(main.xml["com.apple.security.application-groups"] as? [String],
                       ["group.com.sayosign.main", "group.com.sayosign.shared"],
                       "Without explicit management the profile's existing App Groups must be preserved")
    }
}
