import SwiftUI

/// Applies native Liquid Glass on iOS 26 / macOS 26+ with a `.regularMaterial` fallback on earlier SDKs and OSes.
public struct ShaleGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    public let shape: S
    public let isInteractive: Bool

    public init(in shape: S, isInteractive: Bool = false) {
        self.shape = shape
        self.isInteractive = isInteractive
    }

    public func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(isInteractive ? .regular.interactive() : .regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
        #else
        content.background(.regularMaterial, in: shape)
        #endif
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
    func shaleGlassSurface<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(ShaleGlassSurfaceModifier(in: shape, isInteractive: interactive))
    }
}
