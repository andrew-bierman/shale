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

    @Test("ShaleGlassFallbackStyle uses opaque bordered surface under Reduce Transparency and material fallback otherwise")
    func fallbackStyleReduceTransparencyAndTintCalibration() {
        let reducedLightPlain = ShaleGlassFallbackStyle.resolve(
            reduceTransparency: true,
            colorScheme: .light,
            hasTint: false
        )
        #expect(reducedLightPlain.usesOpaqueBackground == true)
        #expect(reducedLightPlain.tintOpacity == 0)
        #expect(reducedLightPlain.borderOpacity == 0.14)

        let reducedDarkTinted = ShaleGlassFallbackStyle.resolve(
            reduceTransparency: true,
            colorScheme: .dark,
            hasTint: true
        )
        #expect(reducedDarkTinted.usesOpaqueBackground == true)
        #expect(reducedDarkTinted.tintOpacity == 0.20)
        #expect(reducedDarkTinted.borderOpacity == 0.20)

        let reducedLightTinted = ShaleGlassFallbackStyle.resolve(
            reduceTransparency: true,
            colorScheme: .light,
            hasTint: true
        )
        #expect(reducedLightTinted.usesOpaqueBackground == true)
        #expect(reducedLightTinted.tintOpacity == 0.12)
        #expect(reducedLightTinted.borderOpacity == 0.14)

        let standardMaterialTinted = ShaleGlassFallbackStyle.resolve(
            reduceTransparency: false,
            colorScheme: .dark,
            hasTint: true
        )
        #expect(standardMaterialTinted.usesOpaqueBackground == false)
        #expect(standardMaterialTinted.tintOpacity == 0.14)
        #expect(standardMaterialTinted.borderOpacity == 0)

        let standardMaterialPlain = ShaleGlassFallbackStyle.resolve(
            reduceTransparency: false,
            colorScheme: .light,
            hasTint: false
        )
        #expect(standardMaterialPlain.usesOpaqueBackground == false)
        #expect(standardMaterialPlain.tintOpacity == 0)
        #expect(standardMaterialPlain.borderOpacity == 0)
    }
}
