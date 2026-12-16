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
        #expect(decoded.defaultViewMode == "Split")
        #expect(decoded.hideInactiveSyntaxMarkers == true)
    }
}
