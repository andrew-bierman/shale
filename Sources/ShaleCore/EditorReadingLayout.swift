import Foundation

/// Dynamic Type scale categories mirrored in `ShaleCore` without importing UIKit or SwiftUI.
///
/// Standard categories (`xSmall` through `xxxLarge`) widen the reading measure modestly so a
/// 65-character column stays ~65 characters as font size grows, while accessibility categories
/// (`accessibility1` through `accessibility5`) give larger text generous horizontal measure and
/// extra inter-line leading so ascenders and descenders never collide.
public enum ReadingTypographyScale: String, CaseIterable, Equatable, Sendable {
    case xSmall
    case small
    case medium
    case large
    case xLarge
    case xxLarge
    case xxxLarge
    case accessibility1
    case accessibility2
    case accessibility3
    case accessibility4
    case accessibility5

    public var isAccessibilityCategory: Bool {
        switch self {
        case .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5:
            return true
        case .xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge:
            return false
        }
    }

    /// Typographic point-size multiplier relative to the user's configured base font size (`.large == 1.0`).
    public var fontScaleFactor: CGFloat {
        switch self {
        case .xSmall: 0.82
        case .small: 0.88
        case .medium: 0.94
        case .large: 1.00
        case .xLarge: 1.12
        case .xxLarge: 1.24
        case .xxxLarge: 1.35
        case .accessibility1: 1.53
        case .accessibility2: 1.76
        case .accessibility3: 2.00
        case .accessibility4: 2.35
        case .accessibility5: 2.75
        }
    }

    /// Measure multiplier keeping line length comfortable across Dynamic Type categories.
    public var measureMultiplier: CGFloat {
        switch self {
        case .xSmall: 0.88
        case .small: 0.94
        case .medium: 0.97
        case .large: 1.00
        case .xLarge: 1.06
        case .xxLarge: 1.12
        case .xxxLarge: 1.18
        case .accessibility1: 1.28
        case .accessibility2: 1.36
        case .accessibility3: 1.44
        case .accessibility4: 1.52
        case .accessibility5: 1.60
        }
    }

    /// Fractional extra leading relative to the scaled font size.
    public var lineSpacingMultiplier: CGFloat {
        switch self {
        case .xSmall, .small: 0.20
        case .medium: 0.21
        case .large: 0.22
        case .xLarge: 0.24
        case .xxLarge: 0.26
        case .xxxLarge: 0.28
        case .accessibility1: 0.30
        case .accessibility2: 0.32
        case .accessibility3: 0.34
        case .accessibility4: 0.35
        case .accessibility5: 0.36
        }
    }
}

/// Resolved adaptive reading geometry and typographic rhythm for a given viewport and Dynamic Type scale.
public struct AdaptiveReadingMetrics: Equatable, Sendable {
    public let horizontalInset: CGFloat
    public let verticalInset: CGFloat
    public let effectiveMaxContentWidth: CGFloat?
    public let renderedContentWidth: CGFloat
    public let scaledFontSize: CGFloat
    public let lineSpacing: CGFloat
    public let paragraphSpacing: CGFloat

    public init(
        horizontalInset: CGFloat,
        verticalInset: CGFloat,
        effectiveMaxContentWidth: CGFloat?,
        renderedContentWidth: CGFloat,
        scaledFontSize: CGFloat,
        lineSpacing: CGFloat,
        paragraphSpacing: CGFloat
    ) {
        self.horizontalInset = horizontalInset
        self.verticalInset = verticalInset
        self.effectiveMaxContentWidth = effectiveMaxContentWidth
        self.renderedContentWidth = renderedContentWidth
        self.scaledFontSize = scaledFontSize
        self.lineSpacing = lineSpacing
        self.paragraphSpacing = paragraphSpacing
    }
}

/// Horizontal content insets and adaptive reading typography for long-form text views.
///
/// Editors apply the returned values as symmetric left/right insets inside the
/// view's own bounds so text stays on a comfortable measure on iPad, iPhone Duo,
/// Stage Manager, Split View, and resizable desktop windows while compact widths
/// preserve readable margins.
public enum EditorReadingLayout {
    /// Reference body font size corresponding to a `1.0` font-ratio reading measure.
    public static let referenceBaseFontSize: CGFloat = 16

    /// Minimum horizontal padding preserved when compacting margins inside narrow Split View / Stage Manager panes.
    public static let minimumCompactPanePadding: CGFloat = 12

    /// The symmetric horizontal inset for a text view of `viewportWidth`.
    ///
    /// Returns `contentPadding` when no reading width is configured, when the
    /// viewport is compact enough that the padded measure already fits, or when
    /// handed a non-positive/non-finite size.
    public static func horizontalInset(
        viewportWidth: CGFloat,
        contentPadding: CGFloat,
        maxContentWidth: CGFloat?
    ) -> CGFloat {
        guard let maxContentWidth,
              maxContentWidth > 0,
              maxContentWidth.isFinite,
              viewportWidth.isFinite else {
            return contentPadding
        }
        let available = viewportWidth - maxContentWidth
        guard available > contentPadding * 2 else { return contentPadding }
        return floor(available / 2)
    }

    /// Computes the Dynamic Type- and font-size-adjusted maximum reading measure.
    ///
    /// Returns `nil` when `baseMaxContentWidth` is unconstrained (`nil`) or non-positive/non-finite.
    public static func effectiveMaxContentWidth(
        baseMaxContentWidth: CGFloat?,
        baseFontSize: CGFloat = referenceBaseFontSize,
        typographyScale: ReadingTypographyScale = .large
    ) -> CGFloat? {
        guard let baseMaxContentWidth,
              baseMaxContentWidth > 0,
              baseMaxContentWidth.isFinite else {
            return nil
        }
        let fontRatio: CGFloat
        if baseFontSize.isFinite, baseFontSize > 0 {
            fontRatio = min(max(baseFontSize / referenceBaseFontSize, 0.85), 1.75)
        } else {
            fontRatio = 1.0
        }
        return round(baseMaxContentWidth * fontRatio * typographyScale.measureMultiplier)
    }

    /// Compacts wide desktop padding gently when running inside narrow iPadOS Split View,
    /// Slide Over, or Stage Manager panes so margins never consume a disproportionate share
    /// of a narrow column, while never expanding beyond `configuredPadding`.
    public static func adaptiveContentPadding(
        viewportWidth: CGFloat,
        configuredPadding: CGFloat,
        isMultitaskingPane: Bool = false
    ) -> CGFloat {
        let safePadding = (configuredPadding.isFinite && configuredPadding >= 0) ? configuredPadding : 0
        guard viewportWidth.isFinite, viewportWidth > 0 else {
            return safePadding
        }
        let shouldCompact = viewportWidth < 440 || (isMultitaskingPane && viewportWidth < 640)
        guard shouldCompact, safePadding > minimumCompactPanePadding else {
            return safePadding
        }
        let proportional = max(minimumCompactPanePadding, floor(viewportWidth * 0.045))
        return min(safePadding, proportional)
    }

    /// Resolves complete adaptive reading geometry and typographic spacing for `viewportWidth`.
    public static func metrics(
        viewportWidth: CGFloat,
        contentPadding: CGFloat,
        maxContentWidth: CGFloat?,
        baseFontSize: CGFloat = referenceBaseFontSize,
        typographyScale: ReadingTypographyScale = .large,
        isMultitaskingPane: Bool = false
    ) -> AdaptiveReadingMetrics {
        let effectivePadding = adaptiveContentPadding(
            viewportWidth: viewportWidth,
            configuredPadding: contentPadding,
            isMultitaskingPane: isMultitaskingPane
        )
        let effectiveMax = effectiveMaxContentWidth(
            baseMaxContentWidth: maxContentWidth,
            baseFontSize: baseFontSize,
            typographyScale: typographyScale
        )
        let horizontal = horizontalInset(
            viewportWidth: viewportWidth,
            contentPadding: effectivePadding,
            maxContentWidth: effectiveMax
        )
        let safeBaseFont: CGFloat
        if baseFontSize.isFinite, baseFontSize > 0 {
            safeBaseFont = min(max(baseFontSize, 9), 72)
        } else {
            safeBaseFont = referenceBaseFontSize
        }
        let scaledFont = (safeBaseFont * typographyScale.fontScaleFactor * 10).rounded() / 10
        let lineSpacing = (scaledFont * typographyScale.lineSpacingMultiplier * 10).rounded() / 10
        let paragraphRatio: CGFloat = typographyScale.isAccessibilityCategory ? 0.90 : 0.75
        let paragraphSpacing = (scaledFont * paragraphRatio).rounded()
        let verticalInset = max(minimumCompactPanePadding, (effectivePadding * 0.75).rounded())
        let renderedWidth: CGFloat
        if viewportWidth.isFinite, viewportWidth > 0 {
            renderedWidth = max(0, viewportWidth - horizontal * 2)
        } else {
            renderedWidth = 0
        }
        return AdaptiveReadingMetrics(
            horizontalInset: horizontal,
            verticalInset: verticalInset,
            effectiveMaxContentWidth: effectiveMax,
            renderedContentWidth: renderedWidth,
            scaledFontSize: scaledFont,
            lineSpacing: lineSpacing,
            paragraphSpacing: paragraphSpacing
        )
    }
}
