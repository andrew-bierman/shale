import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Resolved fallback visual tokens for `ShaleGlassSurfaceModifier` when native Liquid Glass is bypassed.
public struct ShaleGlassFallbackStyle: Equatable, Sendable {
    public let usesOpaqueBackground: Bool
    public let tintOpacity: Double
    public let borderOpacity: Double

    public static func resolve(
        reduceTransparency: Bool,
        colorScheme: ColorScheme,
        hasTint: Bool
    ) -> ShaleGlassFallbackStyle {
        let isDark = colorScheme == .dark
        if reduceTransparency {
            return ShaleGlassFallbackStyle(
                usesOpaqueBackground: true,
                tintOpacity: hasTint ? (isDark ? 0.20 : 0.12) : 0,
                borderOpacity: isDark ? 0.20 : 0.14
            )
        }
        return ShaleGlassFallbackStyle(
            usesOpaqueBackground: false,
            tintOpacity: hasTint ? 0.14 : 0,
            borderOpacity: 0
        )
    }
}

/// Applies native Liquid Glass on iOS 26 / macOS 26+ with an opaque Reduce Transparency surface or `.regularMaterial` fallback on earlier OSes.
public struct ShaleGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    public let shape: S
    public let isInteractive: Bool
    public let tint: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    public init(in shape: S, isInteractive: Bool = false, tint: Color? = nil) {
        self.shape = shape
        self.isInteractive = isInteractive
        self.tint = tint
    }

    public func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *), !reduceTransparency {
            content.glassEffect(resolvedGlass, in: shape)
        } else {
            fallbackSurface(for: content)
        }
        #else
        fallbackSurface(for: content)
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, macOS 26.0, *)
    private var resolvedGlass: Glass {
        var glass: Glass = .regular
        if let tint {
            glass = glass.tint(tint)
        }
        if isInteractive {
            glass = glass.interactive()
        }
        return glass
    }
    #endif

    @ViewBuilder
    private func fallbackSurface(for content: Content) -> some View {
        let style = ShaleGlassFallbackStyle.resolve(
            reduceTransparency: reduceTransparency,
            colorScheme: colorScheme,
            hasTint: tint != nil
        )
        if style.usesOpaqueBackground {
            content
                .background(opaqueFallbackBackground, in: shape)
                .overlay {
                    if let tint, style.tintOpacity > 0 {
                        shape.fill(tint.opacity(style.tintOpacity))
                    }
                }
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(style.borderOpacity), lineWidth: 0.5)
                }
        } else if let tint {
            content
                .background(.regularMaterial, in: shape)
                .background(tint.opacity(style.tintOpacity), in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }

    private var opaqueFallbackBackground: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #elseif os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color.secondary.opacity(0.15)
        #endif
    }
}

/// Groups sibling Liquid Glass surfaces into a `GlassEffectContainer` on iOS 26 / macOS 26+ when Reduce Transparency is off.
public struct ShaleGlassContainer<Content: View>: View {
    public let spacing: CGFloat
    private let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(spacing: CGFloat = 6, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *), !reduceTransparency {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

public extension View {
    func shaleGlassSurface<S: InsettableShape>(
        in shape: S,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(ShaleGlassSurfaceModifier(in: shape, isInteractive: interactive, tint: tint))
    }
}
