import SwiftUI

/// Applies native Liquid Glass on iOS 26 / macOS 26+ with a `.regularMaterial` fallback on earlier SDKs, OSes, or Reduce Transparency.
public struct ShaleGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    public let shape: S
    public let isInteractive: Bool
    public let tint: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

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
        if let tint {
            content
                .background(.regularMaterial, in: shape)
                .background(tint.opacity(0.14), in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

/// Groups sibling Liquid Glass surfaces into a `GlassEffectContainer` on iOS 26 / macOS 26+.
public struct ShaleGlassContainer<Content: View>: View {
    public let spacing: CGFloat
    private let content: Content

    public init(spacing: CGFloat = 6, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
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
