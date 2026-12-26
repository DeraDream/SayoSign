import XCTest

final class SayoSignUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-sayosign.language", "en", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        sleep(3)
    }

    func shot(_ name: String) {
        let full = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        full.name = name
        full.lifetime = .keepAlways
        add(full)
    }

    func tapTab(_ index: Int, _ name: String) {
        let floating = app.buttons["tab.\(index)"]
        if floating.waitForExistence(timeout: 5) {
            XCTAssertTrue(floating.isHittable, "Floating tab \(index) should be tappable")
            floating.tap()
        } else {
            let tabs = app.tabBars.buttons
            XCTAssertGreaterThanOrEqual(tabs.count, 4, "Expected four tabs, found \(tabs.count)")
            let button = tabs.element(boundBy: min(index, tabs.count - 1))
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
        }
        sleep(1)
        shot(name)
    }

    private func openSetting(_ id: String) {
        let button = app.buttons[id]
        for _ in 0..<5 {
            if button.waitForExistence(timeout: 1), button.isHittable {
                button.tap()
                return
            }
            app.swipeUp()
        }
        XCTFail("Could not open " + id)
    }

    private func backToSettingsParent() {
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 3))
        back.tap()
    }

    func testWirelessTransferEntrypointsDoNotStartTheService() {
        tapTab(0, "wireless-library")
        app.buttons["library.add"].tap()
        let entry = app.buttons["library.wireless"]
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        entry.tap()
        let toggle = app.switches["wireless.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.staticTexts["wireless.address"].exists)
        shot("wireless-transfer-off")
        app.buttons["wireless.close"].tap()
        XCTAssertTrue(app.buttons["library.add"].waitForExistence(timeout: 3))

        tapTab(3, "wireless-settings")
        openSetting("settings.wireless")
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.staticTexts["wireless.address"].exists)
        app.buttons["wireless.close"].tap()
        XCTAssertTrue(app.buttons["settings.wireless"].waitForExistence(timeout: 3))
    }

    func testPluginRootAndConfigurableTabs() {
        tapTab(1, "plugin-root")
        XCTAssertTrue(app.buttons["plugins.import"].waitForExistence(timeout: 3))
        tapTab(3, "settings-certificate-entry")
        openSetting("settings.certificates")
        XCTAssertTrue(app.buttons["certificates.add"].waitForExistence(timeout: 3) || app.buttons["certificates.import"].exists)
        app.buttons["Close"].firstMatch.tap()
        openSetting("settings.tabs")
        let hide = app.buttons["tabs.hide.4"]
        XCTAssertTrue(hide.waitForExistence(timeout: 3))
        hide.tap()
        XCTAssertTrue(app.buttons["tabs.show.4"].waitForExistence(timeout: 3))
        app.buttons["Restore defaults"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["tab.4"].waitForExistence(timeout: 3))
    }

    func testDownloadSettingsCanOpenAndClose() {
        tapTab(4, "download-center")
        let settings = app.buttons["downloads.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Download settings"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Status"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
    }

    func testAddSourceSheetShowsRecommendationsWithoutOpeningKeyboard() {
        tapTab(2, "recommended-sources-home")
        app.buttons["sources.add"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let first = app.buttons["sources.recommended.RyukSign"]
        for _ in 0..<4 {
            if first.exists && first.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(first.exists && first.isHittable)
        XCTAssertTrue(app.buttons["sources.recommended.Yuki’s Source"].exists)
        shot("recommended-sources-sheet")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["sources.add"].waitForExistence(timeout: 3))
    }

    func testSettingsHomeAndAppearancePreviews() {
        tapTab(3, "settings-new-home")
        let about = app.buttons["settings.about"]
        let signing = app.buttons["settings.signing"]
        let installation = app.buttons["settings.installation"]
        XCTAssertTrue(about.waitForExistence(timeout: 3))
        XCTAssertTrue(signing.exists && installation.exists)
        XCTAssertLessThanOrEqual(about.frame.maxY, min(signing.frame.minY, installation.frame.minY))
        about.tap()
        let close = app.buttons["about.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        close.tap()

        let modes = ["appearance.system", "appearance.light", "appearance.dark"].map { app.buttons[$0] }
        XCTAssertTrue(modes[0].waitForExistence(timeout: 3))
        let original = modes.first(where: { $0.isSelected })
        defer { if let original, original.isHittable { original.tap() } }
        for choice in modes {
            if !choice.isHittable { app.swipeUp() }
            choice.tap()
            XCTAssertTrue(choice.isSelected)
            XCTAssertEqual(modes.filter { $0.isSelected }.count, 1)
        }
        shot("settings-new-home-dark")
    }

    func testSettingsHierarchy() {
        tapTab(3, "settings-home")
        openSetting("settings.signing")
        XCTAssertTrue(app.buttons["settings.compression"].waitForExistence(timeout: 3))
        backToSettingsParent()
        openSetting("settings.installation")
        XCTAssertTrue(app.buttons["settings.pair"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Install log"].waitForExistence(timeout: 3))
        openSetting("settings.ota")
        XCTAssertTrue(app.buttons["Restart local HTTP server"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Reset local CA"].exists)
        backToSettingsParent()
        backToSettingsParent()
        XCTAssertTrue(app.buttons["settings.installation"].waitForExistence(timeout: 3))
        openSetting("settings.appleID")
        XCTAssertTrue(app.buttons["settings.checkAnisette"].waitForExistence(timeout: 3))
        backToSettingsParent()
    }

    func testRedesignScreens() throws {
        shot("01-library-light-en")

        // Only the separate Sign button opens the signing sheet.
        let demo = app.buttons["library.sign.com.sayosign.demo"]
        if demo.exists { shot("01b-library-with-demo-en") }
        if demo.waitForExistence(timeout: 4) {
            demo.tap()
            sleep(1)
            shot("02-sign-sheet-en")
            XCTAssertTrue(app.textFields["sign.name"].exists)
            XCTAssertFalse(app.switches["sign.exportOnly"].exists)
            let advanced = app.buttons["Advanced settings"].firstMatch
            if !advanced.isHittable { app.swipeUp() }
            advanced.tap()
            app.swipeUp()
            sleep(1)
            shot("03-sign-sheet-options-en")
            app.swipeDown()
            sleep(1)
            if app.buttons["Close"].exists { app.buttons["Close"].tap() }
            sleep(1)
        }

        tapTab(3, "04-settings-certificates-en")
        openSetting("settings.certificates")
        shot("04-certificates-en")
        let add = app.buttons["certificates.add"]
        if add.exists { add.tap() }
        if app.buttons["certificates.appleid"].waitForExistence(timeout: 3) {
            app.buttons["certificates.appleid"].tap()
            sleep(2)
            shot("04b-apple-id-signin-en")
            if app.buttons["appleid.close"].exists { app.buttons["appleid.close"].tap() }
            sleep(1)
        }
        if add.exists { add.tap() }
        if app.buttons["certificates.import"].waitForExistence(timeout: 3) {
            app.buttons["certificates.import"].tap()
            sleep(2)
            shot("05-import-certificate-sheet-en")
            if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }
            sleep(1)
        }

        app.buttons["Close"].firstMatch.tap()
        tapTab(2, "06-sources-en")
        if app.buttons["sources.add"].exists {
            app.buttons["sources.add"].tap()
            sleep(2)
            shot("07-add-source-sheet-en")
            if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }
            sleep(1)
        }

        tapTab(3, "08-settings-en")

        openSetting("settings.installation")
        if app.buttons["settings.pair"].waitForExistence(timeout: 3) {
            openSetting("settings.pair")
            sleep(2)
            shot("08b-pairing-en")
            if app.buttons["pair.close"].exists { app.buttons["pair.close"].tap() }
            sleep(1)
        }

        openSetting("settings.ota")
        // Clear the manifest URL to reveal the local installer setup, and preview it.
        let manifest = app.textFields.matching(
            NSPredicate(format: "value CONTAINS[c] %@ OR placeholderValue CONTAINS[c] %@", "workers.dev", "workers.dev")
        ).firstMatch
        if manifest.waitForExistence(timeout: 3) {
            manifest.tap()
            manifest.clearText()
            app.swipeDown()
            Thread.sleep(forTimeInterval: 0.6)
            let local = app.buttons["settings.localInstaller"]
            for _ in 0..<5 {
                if local.exists && local.isHittable { break }
                app.swipeUp()
                Thread.sleep(forTimeInterval: 0.3)
            }
            if local.exists && local.isHittable {
                local.tap()
                sleep(2)
                shot("08c-local-installer-setup-en")
                app.swipeUp()
                sleep(1)
                shot("08d-local-installer-steps-en")
                if app.buttons["setup.close"].exists { app.buttons["setup.close"].tap() }
                sleep(1)
            }
        }

        backToSettingsParent()
        backToSettingsParent()
        // Return to the top before testing appearance and language.
        for _ in 0..<4 {
            app.swipeDown()
            Thread.sleep(forTimeInterval: 0.25)
        }

        if app.buttons["appearance.dark"].exists {
            app.buttons["appearance.dark"].tap()
            sleep(2)
            shot("09-settings-dark-en")
            app.swipeUp()
            sleep(1)
            shot("10-settings-dark-scrolled-en")
            app.swipeDown()
            sleep(1)
            if app.buttons["appearance.system"].exists { app.buttons["appearance.system"].tap() }
            sleep(1)
        }

        if app.buttons["settings.language"].exists {
            app.buttons["settings.language"].tap()
            sleep(2)
            shot("11-language-picker")
            let arabic = app.buttons["language.ar"]
            if arabic.exists {
                arabic.tap()
                sleep(2)
                shot("12-settings-arabic-rtl")
            }
        }

        // About & credits is now the card at the top of Settings.
        let aboutButton = app.buttons["settings.about"]
        var foundAbout = false
        for _ in 0..<12 {
            if aboutButton.exists && aboutButton.isHittable { foundAbout = true; break }
            app.swipeDown()
            Thread.sleep(forTimeInterval: 0.35)
        }
        if foundAbout {
            aboutButton.tap()
            sleep(2)
            shot("13-about-arabic")
            app.swipeUp()
            sleep(1)
            shot("14-about-credits-arabic")
            if app.buttons["about.close"].exists { app.buttons["about.close"].tap() }
            sleep(1)
        }

        tapTab(1, "15-plugins-arabic")
        tapTab(2, "16-sources-arabic")
        tapTab(0, "17-library-arabic")

        // Switch to a non-system language (French), then prove it survives a cold launch.
        tapTab(3, "18-settings-arabic-again")
        let languageButton = app.buttons["settings.language"]
        for _ in 0..<6 {
            if languageButton.exists && languageButton.isHittable { break }
            app.swipeDown()
            Thread.sleep(forTimeInterval: 0.3)
        }
        if languageButton.exists && languageButton.isHittable {
            languageButton.tap()
            sleep(2)
            if app.buttons["language.fr"].exists {
                app.buttons["language.fr"].tap()
                sleep(2)
                shot("19-settings-french")
            }
        }
        app.terminate()
        let relaunched = XCUIApplication()
        relaunched.launch()
        sleep(3)
        shot("20-relaunch-french-persistence")
        XCTAssertTrue(relaunched.buttons["tab.0"].waitForExistence(timeout: 5),
                      "The floating tab bar should exist after relaunch")
        XCTAssertEqual(relaunched.buttons["tab.0"].label, "Bibliothèque",
                       "The chosen French language should persist after relaunch")
    }
}


extension XCUIElement {
    func clearText() {
        guard let value = value as? String, !value.isEmpty else { return }
        let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count)
        typeText(deletes)
    }
}

final class SayoSignFeatureUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-sayosign.language", "en", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        sleep(3)
    }

    func shot(_ name: String) {
        let full = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        full.name = name
        full.lifetime = .keepAlways
        add(full)
    }

    func tapTab(_ index: Int, _ name: String) {
        let button = app.buttons["tab.\(index)"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Floating tab \(index) should exist")
        XCTAssertTrue(button.isHittable, "Floating tab \(index) should be tappable")
        button.tap()
        sleep(1)
        XCTAssertTrue(app.buttons["tab.\(index)"].isSelected, "Tab \(index) should be selected")
        switch index {
        case 0:
            XCTAssertTrue(app.buttons["library.add"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["settings.language"].exists,
                           "Hidden settings content must stay out of the accessibility tree")
        case 1:
            XCTAssertTrue(app.buttons["plugins.import"].waitForExistence(timeout: 5))
        case 2:
            XCTAssertTrue(app.buttons["sources.add"].waitForExistence(timeout: 5))
        default:
            XCTAssertTrue(app.buttons["settings.language"].waitForExistence(timeout: 5))
        }
        shot(name)
    }

    func scrollTo(_ element: XCUIElement, maxSwipes: Int = 8) -> Bool {
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable { return true }
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.3)
        }
        return element.exists && element.isHittable
    }


    func testAppGroupsEditorShowsAuthorizedGroups() throws {
        tapTab(0, "appgroups-library")
        let row = app.buttons["library.sign.com.sayosign.appgroupsfixture"]
        guard row.waitForExistence(timeout: 4) else {
            throw XCTSkip("Seed the App Groups fixture library entry and certificate to run this visual check")
        }
        XCTAssertTrue(scrollTo(row, maxSwipes: 6))
        row.tap()
        sleep(2)

        let advanced = app.buttons["Advanced settings"].firstMatch
        XCTAssertTrue(scrollTo(advanced))
        advanced.tap()
        let section = app.staticTexts["App Groups"]
        XCTAssertTrue(scrollTo(section, maxSwipes: 6), "The App Groups section should be reachable in the signing screen")
        shot("appgroups-authorized")
        XCTAssertTrue(app.buttons["sign.appgroups.row.group.com.sayosign.main"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["sign.appgroups.row.group.com.sayosign.shared"].exists)

        let field = app.textFields["sign.appgroups.field"]
        if field.waitForExistence(timeout: 3) {
            field.tap()
            field.typeText("group.com.sayosign.unauthorized")
            app.buttons["sign.appgroups.add"].tap()
            sleep(1)
            XCTAssertTrue(app.staticTexts["This App Group is not authorized by the selected provisioning profile."]
                .waitForExistence(timeout: 3))
            shot("appgroups-unauthorized")
        }

        let close = app.buttons["Close"].firstMatch
        if close.exists { close.tap() } else { app.swipeDown() }
    }
    func testFloatingTabNavigation() throws {
        for index in 0..<4 {
            tapTab(index, "tab-\(index)")
            XCTAssertTrue(app.buttons["tab.\(index)"].exists)
        }
        XCTAssertTrue(app.buttons["settings.language"].waitForExistence(timeout: 5) ||
                      app.buttons["tab.3"].exists)
    }



    func testSignedRowOpensMenuAndDeleteCanBeCancelled() throws {
        tapTab(0, "signed-library")
        app.buttons["Signed apps"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library.signed.")).firstMatch
        guard row.waitForExistence(timeout: 3) else { throw XCTSkip("Seed a signed IPA to test its menu") }
        let id = row.identifier
        XCTAssertFalse(app.buttons["Share IPA"].exists)
        XCTAssertTrue(app.buttons[id.replacingOccurrences(of: "library.signed.", with: "library.install.")].exists)
        row.tap()
        XCTAssertTrue(app.buttons["Signing details"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Share IPA"].exists)
        XCTAssertTrue(app.buttons["Copy Bundle ID"].exists)
        shot("signed-row-menu")
        app.buttons["Delete"].tap()
        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        cancel.tap()
        XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 3))
    }

    func testImportedAppOpensSigningScreenAndShowsMissingCertificate() throws {
        tapTab(0, "fixture-library")
        let row = app.buttons["library.row.com.sayosign.importfixture"]
        guard row.waitForExistence(timeout: 4) else {
            throw XCTSkip("Seed ImportFixture.ipa in the app library to run the end-to-end signing-screen check")
        }
        XCTAssertTrue(scrollTo(row, maxSwipes: 6), "The imported fixture row should be reachable")
        row.tap()
        let details = app.buttons["App details"]
        XCTAssertTrue(details.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Share IPA"].exists)
        XCTAssertTrue(app.buttons["Copy Bundle ID"].exists)
        XCTAssertTrue(app.buttons["Install without re-signing"].exists)
        XCTAssertTrue(app.buttons["Delete"].exists)
        XCTAssertFalse(app.textFields["sign.name"].exists)
        shot("fixture-row-menu")
        details.tap()
        let closeDetails = app.buttons["Close"]
        XCTAssertTrue(closeDetails.waitForExistence(timeout: 3))
        closeDetails.tap()
        let signButton = app.buttons["library.sign.com.sayosign.importfixture"]
        XCTAssertTrue(signButton.waitForExistence(timeout: 3))
        signButton.tap()
        sleep(2)
        shot("fixture-sign-screen")

        let sign = app.buttons["Sign"].firstMatch
        XCTAssertTrue(sign.waitForExistence(timeout: 5), "The signing screen should offer Sign")
        let preflight = app.buttons["sign.preflight"]
        XCTAssertTrue(preflight.waitForExistence(timeout: 3) && preflight.isHittable)
        XCTAssertLessThanOrEqual(preflight.frame.maxY, sign.frame.minY + 1)
        XCTAssertGreaterThan(preflight.frame.midX, sign.frame.midX)
        XCTAssertFalse(app.buttons["Signing presets"].exists)
        if app.staticTexts["Add a certificate first"].exists {
            XCTAssertFalse(sign.isEnabled, "Signing must stay disabled until a certificate is selected")
        } else {
            XCTAssertTrue(app.buttons["Change certificate"].waitForExistence(timeout: 3),
                          "A selected certificate should be manageable")
            XCTAssertTrue(sign.isEnabled, "Signing should be available when the profile and certificate are ready")
        }
        shot("fixture-sign-screen-ready")
        let advanced = app.buttons["Advanced settings"].firstMatch
        XCTAssertTrue(scrollTo(advanced), "Advanced settings should be reachable")
        advanced.tap()
        let choosePlugins = app.buttons["sign.selectPlugins"]
        XCTAssertTrue(scrollTo(choosePlugins), "Plugin selector should be reachable")
        choosePlugins.tap()
        let search = app.textFields["pluginPicker.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(choosePlugins.waitForExistence(timeout: 3), "Cancelling the picker must return to signing")

        let close = app.buttons["Close"].firstMatch
        if close.exists { close.tap() } else { app.swipeDown() }
    }
    func testLightAppearanceTour() throws {
        tapTab(3, "light-settings-dark")
        let light = app.buttons["appearance.light"]
        XCTAssertTrue(light.waitForExistence(timeout: 5))
        light.tap()
        sleep(2)
        shot("light-settings")

        tapTab(0, "light-library")
        tapTab(1, "light-plugins")
        tapTab(2, "light-sources")
        tapTab(3, "light-settings-again")

        let row = app.buttons["settings.updates"]
        XCTAssertTrue(scrollTo(row, maxSwipes: 12), "The Updates row should be reachable in Settings")
        row.tap()
        sleep(2)
        shot("light-updates")
        let close = app.buttons["Close"].firstMatch
        if close.exists { close.tap() } else { app.swipeDown() }
        sleep(1)

        for _ in 0..<8 {
            if app.buttons["appearance.system"].exists && app.buttons["appearance.system"].isHittable { break }
            app.swipeDown()
            Thread.sleep(forTimeInterval: 0.25)
        }
        if app.buttons["appearance.system"].exists { app.buttons["appearance.system"].tap() }
    }
    func testUpdatesSheetLoadsRealGitHubRelease() throws {
        let banner = app.buttons["library.update"]
        if banner.waitForExistence(timeout: 20) {
            XCTAssertTrue(banner.isHittable, "The home update banner should be tappable")
            banner.tap()
            sleep(2)
            shot("home-updates-sheet")
            XCTAssertTrue(app.staticTexts["Update available"].waitForExistence(timeout: 6))
            let bannerClose = app.buttons["Close"].firstMatch
            if bannerClose.exists { bannerClose.tap() } else { app.swipeDown() }
            sleep(1)
        }

        tapTab(3, "updates-settings")
        let row = app.buttons["settings.updates"]
        XCTAssertTrue(scrollTo(row, maxSwipes: 10), "The Updates row should be reachable in Settings")
        row.tap()
        sleep(2)
        shot("updates-sheet")

        if let latest = try latestPublishedVersion() {
            XCTAssertTrue(app.staticTexts[latest].waitForExistence(timeout: 20))
            XCTAssertTrue(app.staticTexts["Installed"].exists)
        } else {
            XCTAssertTrue(app.staticTexts["No published releases were found"].waitForExistence(timeout: 20))
        }

        let close = app.buttons["Close"].firstMatch
        if close.exists { close.tap() } else { app.swipeDown() }
        sleep(1)
        XCTAssertTrue(app.buttons["tab.3"].waitForExistence(timeout: 5))
    }

    func testLibrarySearchCounts() throws {
        let imported = app.buttons["Imported"]
        let signed = app.buttons["Signed apps"]
        XCTAssertTrue(imported.waitForExistence(timeout: 5))
        let original = [imported, signed].map { $0.value as? String }
        let field = app.textFields["Search apps"]
        field.tap()
        field.typeText("no-match-" + String(UUID().uuidString.prefix(8)))
        XCTAssertEqual(imported.value as? String, "0")
        XCTAssertEqual(signed.value as? String, "0")
        signed.tap()
        XCTAssertTrue(signed.isSelected)
        app.buttons["Clear"].firstMatch.tap()
        XCTAssertEqual([imported, signed].map { $0.value as? String }, original)
    }

    func testIPAPickerPresentsAndCancels() throws {
        tapTab(0, "import-library")
        let add = app.buttons["library.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let files = app.buttons["Import from Files"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 3))
        files.tap()
        sleep(2)
        shot("import-picker")

        let cancel = app.buttons["Cancel"].firstMatch
        let arabicCancel = app.buttons["إلغاء"].firstMatch
        if cancel.waitForExistence(timeout: 4) {
            cancel.tap()
        } else if arabicCancel.waitForExistence(timeout: 2) {
            arabicCancel.tap()
        } else {
            let nav = app.navigationBars.firstMatch
            XCTAssertTrue(nav.waitForExistence(timeout: 4), "A document picker should be presented")
            nav.buttons.firstMatch.tap()
        }
        sleep(1)
        XCTAssertTrue(app.buttons["tab.0"].waitForExistence(timeout: 5))
    }

    private func latestPublishedVersion() throws -> String? {
        let url = URL(string: "https://api.github.com/repos/DeraDream/SayoSign/releases?per_page=30")!
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SayoSignUITests/1.0", forHTTPHeaderField: "User-Agent")
        let semaphore = DispatchSemaphore(value: 0)
        var payload: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            payload = data
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 20)
        let data = try XCTUnwrap(payload)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let versions = json.compactMap { release -> String? in
            guard release["draft"] as? Bool == false,
                  release["prerelease"] as? Bool == false,
                  let tag = release["tag_name"] as? String else { return nil }
            return tag.first == "v" || tag.first == "V" ? String(tag.dropFirst()) : tag
        }
        return versions.max(by: { numericParts($0).lexicographicallyPrecedes(numericParts($1)) })
    }

    private func numericParts(_ version: String) -> [Int] {
        version.split(separator: "-").first.map(String.init)?.split(separator: ".").map {
            Int($0.prefix { $0.isNumber }) ?? 0
        } ?? []
    }
}
