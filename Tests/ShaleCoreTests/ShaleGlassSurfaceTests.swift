import SwiftUI
import Testing
@testable import ShaleCore

@Suite("ShaleGlassSurface")
struct ShaleGlassSurfaceTests {
    @Test("ShaleGlassSurfaceModifier stores shape and interactivity")
    @MainActor
    func modifierConfiguration() {
        let passive = ShaleGlassSurfaceModifier(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        #expect(passive.isInteractive == false)
        #expect(passive.tint == nil)

        let interactive = ShaleGlassSurfaceModifier(in: Capsule(), isInteractive: true)
        #expect(interactive.isInteractive == true)

        let tinted = ShaleGlassSurfaceModifier(
            in: RoundedRectangle(cornerRadius: 10, style: .continuous),
            isInteractive: false,
            tint: .blue
        )
        #expect(tinted.tint == .blue)
        #expect(tinted.isInteractive == false)

        _ = Text("Format").shaleGlassSurface(in: Capsule(), interactive: true, tint: .accentColor)
    }

    @Test("ShaleGlassContainer preserves spacing")
    @MainActor
    func containerConfiguration() {
        let container = ShaleGlassContainer(spacing: 8) {
            Text("Bold")
            Text("Italic")
        }
        #expect(container.spacing == 8)
    }
}
