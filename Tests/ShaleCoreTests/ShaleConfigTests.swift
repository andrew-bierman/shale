import Foundation
import Testing
@testable import ShaleCore

@Suite("ShaleConfig")
struct ShaleConfigTests {
    @Test("Provides sensible defaults and round-trips pretty JSON")
    func defaultsAndRoundTrip() throws {
        let config = ShaleConfig()
        let data = try config.encodedJSON()
        let decoded = try ShaleConfig.decode(data)
        #expect(decoded == config)
        #expect(decoded.theme == "System")
        #expect(decoded.previewStyle == "GitHub")
    }

    @Test("Decodes partial hand-edited JSON by falling back to defaults")
    func partialJSONDecoding() throws {
        let json = """
        {
          "theme": "Catppuccin",
          "windowTransparency": 0.35,
          "fontSize": 17
        }
        """
        let decoded = try ShaleConfig.decode(Data(json.utf8))
        #expect(decoded.theme == "Catppuccin")
        #expect(decoded.windowTransparency == 0.35)
        #expect(decoded.fontSize == 17)
        #expect(decoded.defaultViewMode == "Inline")
        #expect(decoded.hideInactiveSyntaxMarkers == true)
    }

    @Test("Ignores unknown keys in JSON for forward compatibility")
    func unknownKeysInJSON() throws {
        let json = """
        {
          "theme": "Nord",
          "futureSetting": "experimental",
          "anotherFutureNumber": 42
        }
        """
        let decoded = try ShaleConfig.decode(Data(json.utf8))
        #expect(decoded.theme == "Nord")
        #expect(decoded.validate().isEmpty)
    }

    @Test("Valid default and custom configurations produce zero validation issues")
    func validConfigurations() {
        let defaults = ShaleConfig()
        #expect(defaults.validate().isEmpty)
        #expect(defaults.sanitized() == defaults)

        let custom = ShaleConfig(
            defaultViewMode: "Preview",
            toolbarModeStyle: "Compact Icons",
            theme: "Rosé Pine",
            fontSize: 22.0,
            contentPadding: 12.0,
            readingWidth: "Wide (980pt)",
            lineSpacing: "Relaxed",
            previewStyle: "Default",
            windowTransparency: 0.85,
            vibrancyMaterial: "Sidebar Glass",
            externalReloadBehavior: "Disabled",
            titleBarStyle: "Transparent"
        )
        #expect(custom.validate().isEmpty)
        #expect(custom.sanitized() == custom)
    }

    @Test("Clamps out-of-range numeric values and reports issues")
    func outOfRangeNumbers() {
        let tooLow = ShaleConfig(fontSize: 4.0, contentPadding: -10.0, windowTransparency: -0.5)
        let lowKeys = Set(tooLow.validate().map(\.key))
        #expect(lowKeys == ["fontSize", "contentPadding", "windowTransparency"])

        let sanitizedLow = tooLow.sanitized()
        #expect(sanitizedLow.fontSize == ShaleConfig.fontSizeRange.lowerBound)
        #expect(sanitizedLow.contentPadding == ShaleConfig.contentPaddingRange.lowerBound)
        #expect(sanitizedLow.windowTransparency == ShaleConfig.windowTransparencyRange.lowerBound)
        #expect(sanitizedLow.validate().isEmpty)

        let tooHigh = ShaleConfig(fontSize: 48.0, contentPadding: 128.0, windowTransparency: 1.5)
        let highKeys = Set(tooHigh.validate().map(\.key))
        #expect(highKeys == ["fontSize", "contentPadding", "windowTransparency"])

        let sanitizedHigh = tooHigh.sanitized()
        #expect(sanitizedHigh.fontSize == ShaleConfig.fontSizeRange.upperBound)
        #expect(sanitizedHigh.contentPadding == ShaleConfig.contentPaddingRange.upperBound)
        #expect(sanitizedHigh.windowTransparency == ShaleConfig.windowTransparencyRange.upperBound)
        #expect(sanitizedHigh.validate().isEmpty)
    }

    @Test("Replaces non-finite numeric values (NaN and Infinity) with defaults")
    func nonFiniteNumbers() {
        let defaults = ShaleConfig()
        let config = ShaleConfig(
            fontSize: .nan,
            contentPadding: .infinity,
            windowTransparency: -.infinity
        )
        let issues = config.validate()
        #expect(Set(issues.map(\.key)) == ["fontSize", "contentPadding", "windowTransparency"])

        let sanitized = config.sanitized()
        #expect(sanitized.fontSize == defaults.fontSize)
        #expect(sanitized.contentPadding == defaults.contentPadding)
        #expect(sanitized.windowTransparency == defaults.windowTransparency)
        #expect(sanitized.validate().isEmpty)
    }

    @Test("Resets invalid enum strings to defaults and reports issues")
    func invalidEnumStrings() {
        let defaults = ShaleConfig()
        let config = ShaleConfig(
            defaultViewMode: "Reader",
            toolbarModeStyle: "Floating",
            theme: "Monokai",
            readingWidth: "UltraWide",
            lineSpacing: "Double",
            previewStyle: "Classic",
            vibrancyMaterial: "Mica",
            externalReloadBehavior: "Ignore",
            titleBarStyle: "Acrylic"
        )
        let issues = config.validate()
        let expectedKeys: Set<String> = [
            "defaultViewMode",
            "toolbarModeStyle",
            "theme",
            "readingWidth",
            "lineSpacing",
            "previewStyle",
            "vibrancyMaterial",
            "externalReloadBehavior",
            "titleBarStyle"
        ]
        #expect(Set(issues.map(\.key)) == expectedKeys)

        let sanitized = config.sanitized()
        #expect(sanitized == defaults)
        #expect(sanitized.validate().isEmpty)
    }
}
