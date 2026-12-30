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

/// Multitasking and window-width classification for iPadOS Stage Manager, Split View, Slide Over,
/// iPhone Duo, and desktop windows.
public enum WindowPresentationTier: String, CaseIterable, Equatable, Sendable {
    /// Compact horizontal size class (iPhone portrait/landscape) or invalid/unmeasured width.
    case compact
    /// Regular size class narrower than `minimumSplitWidth` (e.g. 1/3 iPad Split View or slim Stage Manager window).
    case narrowMultitasking
    /// Regular size class wide enough for two workspace panes (`500..<700`), with transient outline sidebar.
    case stageManagerSplit
    /// Regular workspace (`700..<1100`) supporting sidebar + detail or comfortable two-pane split.
    case regularWorkspace
    /// Wide desktop / iPad Pro landscape (`>= 1100`) supporting three simultaneous columns (sidebar + editor + preview).
    case expandedWorkspace
}

/// Deterministic column and pane width allocation for adaptive iPadOS Stage Manager / Split View and desktop windows.
public struct SplitWorkspaceAllocation: Equatable, Sendable {
    public let tier: WindowPresentationTier
    public let showsSidebar: Bool
    public let sidebarWidth: CGFloat
    public let paneCount: Int
    public let primaryPaneWidth: CGFloat
    public let secondaryPaneWidth: CGFloat

    public init(
        tier: WindowPresentationTier,
        showsSidebar: Bool,
        sidebarWidth: CGFloat,
        paneCount: Int,
        primaryPaneWidth: CGFloat,
        secondaryPaneWidth: CGFloat
    ) {
        self.tier = tier
        self.showsSidebar = showsSidebar
        self.sidebarWidth = sidebarWidth
        self.paneCount = paneCount
        self.primaryPaneWidth = primaryPaneWidth
        self.secondaryPaneWidth = secondaryPaneWidth
    }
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

    /// Smallest container width that comfortably fits the outline sidebar alongside both editor and preview panes.
    public static let minimumThreeColumnWorkspaceWidth: CGFloat = 1_100

    /// Ideal width reserved for the persistent outline sidebar when shown beside detail panes.
    public static let idealSidebarWidth: CGFloat = 240

    /// Minimum readable width for an individual workspace pane when allocating sidebar + split columns.
    public static let minimumReadablePaneWidth: CGFloat = 320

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

    /// Classifies a layout proposal into its iPadOS Stage Manager / Split View / desktop presentation tier.
    public static func windowTier(for proposal: LayoutProposal) -> WindowPresentationTier {
        guard proposal.horizontalSizeClass == .regular,
              proposal.width.isFinite,
              proposal.width > 0 else {
            return .compact
        }
        if proposal.width < minimumSplitWidth {
            return .narrowMultitasking
        }
        if proposal.width < minimumSidebarWorkspaceWidth {
            return .stageManagerSplit
        }
        if proposal.width < minimumThreeColumnWorkspaceWidth {
            return .regularWorkspace
        }
        return .expandedWorkspace
    }

    /// Whether the container can show the outline sidebar alongside both editor and preview panes simultaneously.
    ///
    /// Accessibility Dynamic Type categories keep workspace panes wider by shedding simultaneous three-column density.
    public static func showsThreeColumnWorkspace(for proposal: LayoutProposal) -> Bool {
        proposal.horizontalSizeClass == .regular
            && !proposal.usesAccessibilityTextSizes
            && proposal.width.isFinite
            && proposal.width >= minimumThreeColumnWorkspaceWidth
    }

    /// Allocates sidebar and workspace pane widths across iPadOS Split View, Stage Manager, iPhone Duo, and desktop windows.
    ///
    /// When a window is too narrow for three columns, the persistent outline sidebar yields before the user's
    /// requested two-pane editor/preview split so neither content column drops below a readable measure.
    public static func splitWorkspaceAllocation(
        for proposal: LayoutProposal,
        prefersSidebar: Bool = true,
        prefersSplitPanes: Bool = true,
        dividerWidth: CGFloat = 1
    ) -> SplitWorkspaceAllocation {
        let tier = windowTier(for: proposal)
        let totalWidth = (proposal.width.isFinite && proposal.width > 0) ? proposal.width : 0
        let safeDivider = (dividerWidth.isFinite && dividerWidth >= 0) ? dividerWidth : 1

        switch tier {
        case .compact, .narrowMultitasking:
            return SplitWorkspaceAllocation(
                tier: tier,
                showsSidebar: false,
                sidebarWidth: 0,
                paneCount: 1,
                primaryPaneWidth: totalWidth,
                secondaryPaneWidth: 0
            )

        case .stageManagerSplit, .regularWorkspace, .expandedWorkspace:
            let minPaneWidth: CGFloat = proposal.usesAccessibilityTextSizes
                ? round(minimumReadablePaneWidth * 1.35)
                : minimumReadablePaneWidth

            if prefersSidebar && prefersSplitPanes {
                let threeColumnAvailable = totalWidth - idealSidebarWidth - safeDivider * 2
                if showsThreeColumnWorkspace(for: proposal), threeColumnAvailable >= minPaneWidth * 2 {
                    let primary = floor(threeColumnAvailable / 2)
                    let secondary = max(0, threeColumnAvailable - primary)
                    return SplitWorkspaceAllocation(
                        tier: tier,
                        showsSidebar: true,
                        sidebarWidth: idealSidebarWidth,
                        paneCount: 2,
                        primaryPaneWidth: primary,
                        secondaryPaneWidth: secondary
                    )
                }

                // Yield persistent sidebar so the two requested split panes remain readable,
                // unless accessibility text sizes make two panes narrower than `minPaneWidth`.
                let twoPaneAvailable = totalWidth - safeDivider
                if !proposal.usesAccessibilityTextSizes || twoPaneAvailable >= minPaneWidth * 2 {
                    let primary = floor(max(0, twoPaneAvailable) / 2)
                    let secondary = max(0, twoPaneAvailable - primary)
                    return SplitWorkspaceAllocation(
                        tier: tier,
                        showsSidebar: false,
                        sidebarWidth: 0,
                        paneCount: 2,
                        primaryPaneWidth: primary,
                        secondaryPaneWidth: secondary
                    )
                }

                // Accessibility text sizes in a mid-sized window: keep single wide content column
                // (with sidebar only if `totalWidth` comfortably exceeds sidebar + `minPaneWidth`).
                let withSidebar = totalWidth - idealSidebarWidth - safeDivider
                if showsSidebarAlongsideDetail(containerWidth: totalWidth, horizontalSizeClass: proposal.horizontalSizeClass),
                   withSidebar >= minPaneWidth {
                    return SplitWorkspaceAllocation(
                        tier: tier,
                        showsSidebar: true,
                        sidebarWidth: idealSidebarWidth,
                        paneCount: 1,
                        primaryPaneWidth: withSidebar,
                        secondaryPaneWidth: 0
                    )
                }
                return SplitWorkspaceAllocation(
                    tier: tier,
                    showsSidebar: false,
                    sidebarWidth: 0,
                    paneCount: 1,
                    primaryPaneWidth: totalWidth,
                    secondaryPaneWidth: 0
                )
            }

            if prefersSplitPanes {
                let twoPaneAvailable = totalWidth - safeDivider
                if !proposal.usesAccessibilityTextSizes || twoPaneAvailable >= minPaneWidth * 2 {
                    let primary = floor(max(0, twoPaneAvailable) / 2)
                    let secondary = max(0, twoPaneAvailable - primary)
                    return SplitWorkspaceAllocation(
                        tier: tier,
                        showsSidebar: false,
                        sidebarWidth: 0,
                        paneCount: 2,
                        primaryPaneWidth: primary,
                        secondaryPaneWidth: secondary
                    )
                }
                return SplitWorkspaceAllocation(
                    tier: tier,
                    showsSidebar: false,
                    sidebarWidth: 0,
                    paneCount: 1,
                    primaryPaneWidth: totalWidth,
                    secondaryPaneWidth: 0
                )
            }

            if prefersSidebar,
               showsSidebarAlongsideDetail(
                   containerWidth: totalWidth,
                   horizontalSizeClass: proposal.horizontalSizeClass
               ) {
                let detail = max(0, totalWidth - idealSidebarWidth - safeDivider)
                if detail >= minPaneWidth {
                    return SplitWorkspaceAllocation(
                        tier: tier,
                        showsSidebar: true,
                        sidebarWidth: idealSidebarWidth,
                        paneCount: 1,
                        primaryPaneWidth: detail,
                        secondaryPaneWidth: 0
                    )
                }
            }

            return SplitWorkspaceAllocation(
                tier: tier,
                showsSidebar: false,
                sidebarWidth: 0,
                paneCount: 1,
                primaryPaneWidth: totalWidth,
                secondaryPaneWidth: 0
            )
        }
    }
}
