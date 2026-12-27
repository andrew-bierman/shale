import Foundation

/// Size-class-like input for layout decisions.
///
/// Mirrors SwiftUI's horizontal and vertical size classes without importing SwiftUI so the
/// policy stays pure and testable in `ShaleCore`. Platforms that do not report size classes
/// (macOS) should map their context to `.regular`.
public enum LayoutSizeClass: String, CaseIterable, Equatable, Sendable {
    case compact
    case regular
}

/// The space proposed to a view together with its size-class-like context.
///
/// Width and height are the proposed sizes, not global screen dimensions. Read them from the
/// view's current proposal; do not cache them in app or model state across resizes.
public struct LayoutProposal: Equatable, Sendable {
    public var width: CGFloat
    public var height: CGFloat
    public var horizontalSizeClass: LayoutSizeClass
    public var verticalSizeClass: LayoutSizeClass
    /// Accessibility text sizes keep card content in a single column.
    public var usesAccessibilityTextSizes: Bool

    public init(
        width: CGFloat,
        height: CGFloat,
        horizontalSizeClass: LayoutSizeClass = .regular,
        verticalSizeClass: LayoutSizeClass = .regular,
        usesAccessibilityTextSizes: Bool = false
    ) {
        self.width = width
        self.height = height
        self.horizontalSizeClass = horizontalSizeClass
        self.verticalSizeClass = verticalSizeClass
        self.usesAccessibilityTextSizes = usesAccessibilityTextSizes
    }
}

/// Compact vs. split presentation capacity for two-pane content.
public enum LayoutMode: String, CaseIterable, Equatable, Sendable {
    /// A single pane or stacked presentation.
    case compact
    /// Two panes or peer regions side by side.
    case split
}

/// Structural classification of a screen, checked before choosing a fold technique.
///
/// The order mirrors the iPhone Duo decision order: system navigation containers first,
/// two-column reflow for card/feed scrolling content, arrangements for peer regions,
/// inspector for supplementary panels, and reserved regions only for custom edge-to-edge chrome.
public enum ScreenStructure: String, CaseIterable, Equatable, Sendable {
    /// Rows that push further screens (settings, mailboxes, folders, outlines).
    /// `NavigationSplitView` handles compact and regular widths itself.
    case navigationRows
    /// Cards or a feed inside one `ScrollView`.
    case scrollingCards
    /// Two peer regions without navigation (media and controls, visual and copy).
    case peerRegions
    /// Primary content plus a supplementary queue or panel.
    case contentWithSupplementary
    /// Custom edge-to-edge chrome that standard containers cannot express.
    case customEdgeToEdgeChrome
}

/// The fold/large-display technique that applies to a screen in a given proposal.
public enum FoldTechnique: String, CaseIterable, Equatable, Sendable {
    /// Standard `NavigationSplitView`; collapses by itself on compact width.
    case navigationSplitView
    /// One column; no fold-specific technique.
    case singleColumn
    /// Two-column reflow with the gutter over a vertical fold.
    case twoColumnReflow
    /// `ArrangementView` with `.split` (iOS 27.1+), with an equivalent HStack/VStack fallback.
    case arrangementSplit
    /// Peer regions stacked vertically; no side-by-side split.
    case stackedRegions
    /// `.inspector` attached around the `NavigationStack`, never on a pushed screen.
    case inspector
    /// Query `reservedRegions` for custom edge-to-edge chrome only.
    case reservedRegions
}

/// Pure, width- and size-class-driven layout choices shared by app views and tests.
public enum LayoutPolicy {
    /// Smallest offered width that can show two workspace panes (editor and preview) side by side.
    public static let minimumSplitWidth: CGFloat = 500

    /// Smallest offered width at which scrolling card content reflows into two columns.
    public static let minimumTwoColumnWidth: CGFloat = 640

    /// Smallest offered width that can show two peer regions side by side.
    public static let minimumPeerSplitWidth: CGFloat = minimumSplitWidth

    /// Smallest container width that keeps the outline sidebar beside a usable detail column:
    /// the sidebar's ideal width plus a comfortable single-pane measure.
    public static let minimumSidebarWorkspaceWidth: CGFloat = 700

    /// Whether the outline sidebar can sit beside the detail without crushing it.
    ///
    /// Narrow regular-width containers (an iPhone Duo pane, a slim Stage Manager or Split View
    /// window) show the detail alone and keep the outline one tap away. Compact stays with
    /// `NavigationSplitView`'s own collapse, so it reports `false` here and never overrides it.
    /// Non-finite or unmeasured (zero) widths report `true` so first layout keeps the default.
    public static func showsSidebarAlongsideDetail(
        containerWidth: CGFloat,
        horizontalSizeClass: LayoutSizeClass = .regular
    ) -> Bool {
        guard horizontalSizeClass == .regular else { return false }
        guard containerWidth.isFinite, containerWidth > 0 else { return true }
        return containerWidth >= minimumSidebarWorkspaceWidth
    }

    /// Compact vs. split presentation for two-pane navigation or workspace content.
    public static func layoutMode(for proposal: LayoutProposal) -> LayoutMode {
        showsSplitPanes(
            availableWidth: proposal.width,
            horizontalSizeClass: proposal.horizontalSizeClass
        ) ? .split : .compact
    }

    /// Whether the offered width can show two workspace panes side by side.
    ///
    /// Compact horizontal size class always stays compact, even on wide landscape phones,
    /// so compact iPhone layouts keep their existing behavior.
    public static func showsSplitPanes(
        availableWidth: CGFloat,
        horizontalSizeClass: LayoutSizeClass = .regular
    ) -> Bool {
        horizontalSizeClass == .regular
            && availableWidth.isFinite
            && availableWidth >= minimumSplitWidth
    }

    /// Whether scrolling card content should reflow into two columns.
    ///
    /// Requires regular width, enough space for two usable columns, and non-accessibility text
    /// sizes. Roughly square proposals follow width exactly like any other proposal.
    public static func reflowsIntoTwoColumns(for proposal: LayoutProposal) -> Bool {
        reflowsIntoTwoColumns(
            availableWidth: proposal.width,
            horizontalSizeClass: proposal.horizontalSizeClass,
            usesAccessibilityTextSizes: proposal.usesAccessibilityTextSizes
        )
    }

    /// Convenience overload for card reflow decisions that only have width and size class.
    public static func reflowsIntoTwoColumns(
        availableWidth: CGFloat,
        horizontalSizeClass: LayoutSizeClass = .regular,
        usesAccessibilityTextSizes: Bool = false
    ) -> Bool {
        horizontalSizeClass == .regular
            && !usesAccessibilityTextSizes
            && availableWidth.isFinite
            && availableWidth >= minimumTwoColumnWidth
    }

    /// Number of columns for scrolling card content: always one or two.
    public static func cardColumnCount(for proposal: LayoutProposal) -> Int {
        reflowsIntoTwoColumns(for: proposal) ? 2 : 1
    }

    /// Number of workspace panes side by side: always one or two.
    public static func workspaceColumnCount(for proposal: LayoutProposal) -> Int {
        layoutMode(for: proposal) == .split ? 2 : 1
    }

    /// Chooses the fold technique for a screen structure in the current proposal.
    public static func foldTechnique(
        for structure: ScreenStructure,
        in proposal: LayoutProposal
    ) -> FoldTechnique {
        switch structure {
        case .navigationRows:
            // NavigationSplitView adapts to compact width on its own; no Duo-specific branch.
            return .navigationSplitView
        case .scrollingCards:
            return reflowsIntoTwoColumns(for: proposal) ? .twoColumnReflow : .singleColumn
        case .peerRegions:
            return showsSplitPanes(
                availableWidth: proposal.width,
                horizontalSizeClass: proposal.horizontalSizeClass
            ) ? .arrangementSplit : .stackedRegions
        case .contentWithSupplementary:
            return .inspector
        case .customEdgeToEdgeChrome:
            return .reservedRegions
        }
    }

    /// Convenience overload for views that hold width, height, and size classes separately.
    public static func foldTechnique(
        for structure: ScreenStructure,
        width: CGFloat,
        height: CGFloat,
        horizontalSizeClass: LayoutSizeClass = .regular,
        verticalSizeClass: LayoutSizeClass = .regular,
        usesAccessibilityTextSizes: Bool = false
    ) -> FoldTechnique {
        foldTechnique(
            for: structure,
            in: LayoutProposal(
                width: width,
                height: height,
                horizontalSizeClass: horizontalSizeClass,
                verticalSizeClass: verticalSizeClass,
                usesAccessibilityTextSizes: usesAccessibilityTextSizes
            )
        )
    }
}
