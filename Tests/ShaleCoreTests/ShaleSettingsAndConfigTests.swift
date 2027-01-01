import Foundation
import SwiftUI
import Testing
@testable import ShaleCore

@Suite("ShaleSettings, Expanded ShaleConfig, and Glass Accessibility")
struct ShaleSettingsAndConfigTests {
    @Test("New editor and export config options default, round-trip, and decode leniently")
    func newEditorAndExportConfigOptions() throws {
        let defaults = ShaleConfig.defaultConfig
        #expect(defaults.editorAutoClosePairs == true)
        #expect(defaults.exportTheme == "System")
        #expect(defaults.exportIncludeTableOfContents == false)
        #expect(defaults.exportIncludePrintStyles == true)
        #expect(defaults.validate().isEmpty)

        var custom = defaults
        custom.editorAutoClosePairs = false
        custom.exportTheme = "Sepia"
        custom.exportIncludeTableOfContents = true
        custom.exportIncludePrintStyles = false

        let encoded = try custom.encodedJSON()
        let decoded = try ShaleConfig.decode(encoded)
        #expect(decoded == custom)
        #expect(decoded.validate().isEmpty)

        // Partial legacy JSON missing the new keys falls back cleanly to defaults.
        let legacyJSON = Data(#"{"theme":"Nord","fontSize":16}"#.utf8)
        let fromLegacy = try ShaleConfig.decode(legacyJSON)
        #expect(fromLegacy.theme == "Nord")
        #expect(fromLegacy.editorAutoClosePairs == defaults.editorAutoClosePairs)
        #expect(fromLegacy.exportTheme == defaults.exportTheme)
        #expect(fromLegacy.exportIncludeTableOfContents == defaults.exportIncludeTableOfContents)
        #expect(fromLegacy.exportIncludePrintStyles == defaults.exportIncludePrintStyles)

        // Wrong JSON types fall back individually without dropping valid keys.
        let wrongTypes = Data(#"{"exportTheme":42,"editorAutoClosePairs":"yes","exportIncludeTableOfContents":true}"#.utf8)
        let recovered = try ShaleConfig.decode(wrongTypes)
        #expect(recovered.exportTheme == "System")
        #expect(recovered.editorAutoClosePairs == true)
        #expect(recovered.exportIncludeTableOfContents == true)
    }

    @Test("showMarkdownSymbols defaults to Never and reads the on/off setting it replaced", arguments: [
        (#"{}"#, MarkdownSymbols.never),
        (#"{"hideInactiveSyntaxMarkers": false}"#, .always),
        (#"{"hideInactiveSyntaxMarkers": true}"#, .never),
        (#"{"hideInactiveSyntaxMarkers": false, "showMarkdownSymbols": "Active Line"}"#, .activeLine),
        (#"{"hideInactiveSyntaxMarkers": "no"}"#, .never),
    ])
    func showMarkdownSymbols(json: String, expected: MarkdownSymbols) throws {
        #expect(ShaleConfig.allowedMarkdownSymbols == MarkdownSymbols.allCases.map(\.rawValue))
        let config = try ShaleConfig.decode(Data(json.utf8))
        #expect(config.showMarkdownSymbols == expected.rawValue)
        #expect(config.validate().isEmpty)
        let saved = try config.encodedJSON()
        #expect(try ShaleConfig.decode(saved) == config)
        #expect(!String(decoding: saved, as: UTF8.self).contains("hideInactiveSyntaxMarkers"))
    }

    @Test("launchBehavior defaults to the welcome window, round-trips, and rejects unknown values")
    func launchBehavior() throws {
        #expect(ShaleConfig.allowedLaunchBehaviors == LaunchBehavior.allCases.map(\.rawValue))
        #expect(ShaleConfig.defaultConfig.launchBehavior == LaunchBehavior.welcome.rawValue)
        #expect(try ShaleConfig.decode(Data("{}".utf8)).launchBehavior == LaunchBehavior.welcome.rawValue)

        var config = ShaleConfig.defaultConfig
        config.launchBehavior = LaunchBehavior.blankNote.rawValue
        #expect(try ShaleConfig.decode(config.encodedJSON()) == config)
        #expect(config.validate().isEmpty)
        #expect(config.sanitized() == config)

        config.launchBehavior = "Last Document"
        #expect(config.validate().map(\.key) == ["launchBehavior"])
        #expect(config.sanitized().launchBehavior == LaunchBehavior.welcome.rawValue)
    }

    @Test("Invalid exportTheme is reported by validate() and reset by sanitized()")
    func exportThemeValidationAndSanitization() {
        var config = ShaleConfig()
        config.exportTheme = "Neon"

        let issues = config.validate()
        #expect(issues.map(\.key) == ["exportTheme"])

        let sanitized = config.sanitized()
        #expect(sanitized.exportTheme == "System")
        #expect(sanitized.validate().isEmpty)

        for allowed in ShaleConfig.allowedExportThemes {
            config.exportTheme = allowed
            #expect(config.validate().isEmpty, "Expected \(allowed) to be valid")
        }
    }

    @Test("ShaleGlassFallbackStyle adapts opacity and borders across Reduce Transparency and color schemes")
    func glassFallbackAccessibilityTokens() {
        let reducedDarkTinted = ShaleGlassFallbackStyle.resolve(
            reduceTransparency: true,
            colorScheme: .dark,
            hasTint: true
        )
        #expect(reducedDarkTinted.usesOpaqueBackground)
        #expect(reducedDarkTinted.tintOpacity == 0.20)
        #expect(reducedDarkTinted.borderOpacity == 0.20)

        let reducedLightUntinted = ShaleGlassFallbackStyle.resolve(
            reduceTransparency: true,
            colorScheme: .light,
            hasTint: false
        )
        #expect(reducedLightUntinted.usesOpaqueBackground)
        #expect(reducedLightUntinted.tintOpacity == 0)
        #expect(reducedLightUntinted.borderOpacity == 0.14)

        let translucentTinted = ShaleGlassFallbackStyle.resolve(
            reduceTransparency: false,
            colorScheme: .dark,
            hasTint: true
        )
        #expect(!translucentTinted.usesOpaqueBackground)
        #expect(translucentTinted.tintOpacity == 0.14)
        #expect(translucentTinted.borderOpacity == 0)
    }
}
