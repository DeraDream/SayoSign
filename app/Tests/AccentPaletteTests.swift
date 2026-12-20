import SwiftUI
import XCTest
@testable import SayoSign

final class AccentPaletteTests: XCTestCase {
    func testNormalizesOnlySixDigitRGB() {
        XCTAssertEqual(AccentPalette(" 0aB3ef ")?.hex, "#0AB3EF")
        XCTAssertEqual(AccentPalette("#00000a")?.hex, "#00000A")
        for invalid in ["", "#123", "##123456", "#12345678", "ZZ0011", "+12345"] {
            XCTAssertNil(AccentPalette(invalid))
        }
    }

    func testPickerRoundTripAndButtonContrast() throws {
        let light = try XCTUnwrap(AccentPalette("#FAF089"))
        XCTAssertEqual(AccentPalette.hex(from: light.fill), light.hex)
        XCTAssertEqual(light.onFill, Color.black)
        XCTAssertEqual(AccentPalette("#000000")?.onFill, Color.white)
    }

    func testExistingSettingsAndPersistence() throws {
        let decoder = JSONDecoder()
        for json in [#"{"appearance":2}"#, #"{"appearance":2,"accentHex":"invalid"}"#] {
            let settings = try decoder.decode(AppSettings.self, from: Data(json.utf8))
            XCTAssertEqual(settings.appearance, 2)
            XCTAssertEqual(settings.accentHex, AccentPalette.defaultHex)
        }
        var settings = AppSettings()
        settings.accentHex = "#ABCDEF"
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try decoder.decode(AppSettings.self, from: data), settings)
    }
}
