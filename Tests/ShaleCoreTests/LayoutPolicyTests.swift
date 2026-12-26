import Foundation
import Testing
@testable import ShaleCore

@Suite("LayoutPolicy")
struct LayoutPolicyTests {
    // MARK: - Compact iPhone parity

    @Test("Compact iPhone portrait stays compact and single column")
    func compactiPhonePortrait() {
        let proposal = LayoutProposal(
            width: 393,
            height: 852,
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular
        )
        #expect(LayoutPolicy.layoutMode(for: proposal) == .compact)
        #expect(LayoutPolicy.showsSplitPanes(availableWidth: 393, horizontalSizeClass: .compact) == false)
        #expect(LayoutPolicy.workspaceColumnCount(for: proposal) == 1)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == false)
        #expect(LayoutPolicy.cardColumnCount(for: proposal) == 1)
    }

    @Test("Compact iPhone landscape stays compact even when width passes the split threshold")
    func compactiPhoneLandscapeParity() {
        let proposal = LayoutProposal(
            width: 932,
            height: 430,
            horizontalSizeClass: .compact,
            verticalSizeClass: .compact
        )
        #expect(LayoutPolicy.layoutMode(for: proposal) == .compact)
        #expect(LayoutPolicy.showsSplitPanes(availableWidth: 932, horizontalSizeClass: .compact) == false)
        #expect(LayoutPolicy.workspaceColumnCount(for: proposal) == 1)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == false)
        #expect(LayoutPolicy.cardColumnCount(for: proposal) == 1)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) == .singleColumn)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) == .stackedRegions)
    }

    @Test("Compact horizontal size class forces compact layout at every width")
    func compactSizeClassBeatsWidth() {
        for width in stride(from: CGFloat(0), through: 2_000, by: 25) {
            let proposal = LayoutProposal(width: width, height: 800, horizontalSizeClass: .compact)
            #expect(LayoutPolicy.layoutMode(for: proposal) == .compact)
            #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == false)
            #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) == .stackedRegions)
        }
    }

    // MARK: - Extremes

    @Test("Narrowest regular-width proposal stays compact")
    func narrowestProposal() {
        let proposal = LayoutProposal(width: 320, height: 568, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.layoutMode(for: proposal) == .compact)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == false)
        #expect(LayoutPolicy.foldTechnique(for: .navigationRows, in: proposal) == .navigationSplitView)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) == .singleColumn)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) == .stackedRegions)
        #expect(LayoutPolicy.foldTechnique(for: .contentWithSupplementary, in: proposal) == .inspector)
        #expect(LayoutPolicy.foldTechnique(for: .customEdgeToEdgeChrome, in: proposal) == .reservedRegions)
    }

    @Test("Widest regular-width proposal splits panes and reflows cards into two columns")
    func widestProposal() {
        let proposal = LayoutProposal(width: 2_732, height: 2_048, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.layoutMode(for: proposal) == .split)
        #expect(LayoutPolicy.workspaceColumnCount(for: proposal) == 2)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == true)
        #expect(LayoutPolicy.cardColumnCount(for: proposal) == 2)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) == .twoColumnReflow)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) == .arrangementSplit)
    }

    @Test("Shortest regular-width proposal still splits horizontally")
    func shortestProposal() {
        let proposal = LayoutProposal(
            width: 1_000,
            height: 320,
            horizontalSizeClass: .regular,
            verticalSizeClass: .compact
        )
        #expect(LayoutPolicy.layoutMode(for: proposal) == .split)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == true)
        #expect(LayoutPolicy.cardColumnCount(for: proposal) == 2)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) == .twoColumnReflow)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) == .arrangementSplit)
    }

    @Test("Tallest narrow proposal stays compact and single column")
    func tallestProposal() {
        let proposal = LayoutProposal(width: 360, height: 5_000, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.layoutMode(for: proposal) == .compact)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == false)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) == .singleColumn)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) == .stackedRegions)
    }

    @Test("Roughly square proposals follow the width thresholds")
    func roughlySquareProposals() {
        let belowTwoColumn = LayoutProposal(width: 600, height: 600, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.layoutMode(for: belowTwoColumn) == .split)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(for: belowTwoColumn) == false)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: belowTwoColumn) == .singleColumn)

        let twoColumn = LayoutProposal(width: 640, height: 640, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.layoutMode(for: twoColumn) == .split)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(for: twoColumn) == true)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: twoColumn) == .twoColumnReflow)

        let wideSquare = LayoutProposal(width: 1_000, height: 1_000, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.layoutMode(for: wideSquare) == .split)
        #expect(LayoutPolicy.cardColumnCount(for: wideSquare) == 2)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: wideSquare) == .arrangementSplit)
    }

    @Test("Height does not change horizontal layout decisions")
    func heightIndependence() {
        let heights: [CGFloat] = [0, 320, 430, 640, 852, 1_024, 2_048, 5_000]
        for width in stride(from: CGFloat(300), through: 1_400, by: 20) {
            let baseline = LayoutPolicy.foldTechnique(
                for: .scrollingCards,
                width: width,
                height: heights[0]
            )
            let peerBaseline = LayoutPolicy.foldTechnique(for: .peerRegions, width: width, height: heights[0])
            for height in heights {
                let proposal = LayoutProposal(width: width, height: height)
                #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) == baseline)
                #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) == peerBaseline)
            }
        }
    }

    // MARK: - Thresholds

    @Test("Workspace split threshold is inclusive at 500 and excludes 499")
    func splitThreshold() {
        #expect(LayoutPolicy.showsSplitPanes(availableWidth: 499) == false)
        #expect(LayoutPolicy.showsSplitPanes(availableWidth: 500) == true)
        #expect(LayoutPolicy.showsSplitPanes(availableWidth: 501) == true)
        #expect(LayoutPolicy.workspaceColumnCount(for: LayoutProposal(width: 500, height: 700)) == 2)
        #expect(LayoutPolicy.workspaceColumnCount(for: LayoutProposal(width: 499.9, height: 700)) == 1)
    }

    @Test("Card reflow threshold is inclusive at 640 and excludes 639")
    func reflowThreshold() {
        #expect(LayoutPolicy.reflowsIntoTwoColumns(availableWidth: 639) == false)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(availableWidth: 640) == true)
        #expect(LayoutPolicy.reflowsIntoTwoColumns(availableWidth: 641) == true)
        #expect(LayoutPolicy.cardColumnCount(for: LayoutProposal(width: 640, height: 480)) == 2)
        #expect(LayoutPolicy.cardColumnCount(for: LayoutProposal(width: 639.9, height: 480)) == 1)
    }

    // MARK: - Size-class and text-size inputs

    @Test("Accessibility text sizes keep cards in one column without forcing panes together")
    func accessibilityTextSizes() {
        let proposal = LayoutProposal(
            width: 1_200,
            height: 900,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            usesAccessibilityTextSizes: true
        )
        #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == false)
        #expect(LayoutPolicy.cardColumnCount(for: proposal) == 1)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) == .singleColumn)
        // Workspace panes are unaffected by Dynamic Type.
        #expect(LayoutPolicy.layoutMode(for: proposal) == .split)
        #expect(LayoutPolicy.workspaceColumnCount(for: proposal) == 2)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) == .arrangementSplit)
    }

    @Test("Vertical size class never changes horizontal decisions")
    func verticalSizeClassIndependence() {
        let widths: [CGFloat] = [320, 499, 500, 639, 640, 932, 1_366]
        for width in widths {
            let regular = LayoutProposal(
                width: width,
                height: 600,
                horizontalSizeClass: .regular,
                verticalSizeClass: .regular
            )
            let verticalCompact = LayoutProposal(
                width: width,
                height: 320,
                horizontalSizeClass: .regular,
                verticalSizeClass: .compact
            )
            #expect(LayoutPolicy.layoutMode(for: regular) == LayoutPolicy.layoutMode(for: verticalCompact))
            #expect(LayoutPolicy.reflowsIntoTwoColumns(for: regular) == LayoutPolicy.reflowsIntoTwoColumns(for: verticalCompact))
            #expect(
                LayoutPolicy.foldTechnique(for: .scrollingCards, in: regular)
                    == LayoutPolicy.foldTechnique(for: .scrollingCards, in: verticalCompact)
            )
        }
    }

    // MARK: - Structural decision order

    @Test("Navigation rows always use NavigationSplitView, even on compact width")
    func navigationRowsUseSplitView() {
        let compact = LayoutProposal(width: 393, height: 852, horizontalSizeClass: .compact)
        let regular = LayoutProposal(width: 1_200, height: 900, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.foldTechnique(for: .navigationRows, in: compact) == .navigationSplitView)
        #expect(LayoutPolicy.foldTechnique(for: .navigationRows, in: regular) == .navigationSplitView)
    }

    @Test("Supplementary panels always use an inspector and custom chrome uses reserved regions")
    func supplementaryAndChromeTechniques() {
        for width in stride(from: CGFloat(200), through: 1_600, by: 100) {
            for sizeClass in LayoutSizeClass.allCases {
                let proposal = LayoutProposal(width: width, height: 800, horizontalSizeClass: sizeClass)
                #expect(
                    LayoutPolicy.foldTechnique(for: .contentWithSupplementary, in: proposal) == .inspector
                )
                #expect(
                    LayoutPolicy.foldTechnique(for: .customEdgeToEdgeChrome, in: proposal) == .reservedRegions
                )
            }
        }
    }

    @Test("Peer regions split only when the proposal can show two panes")
    func peerRegionsTechnique() {
        let compact = LayoutProposal(width: 393, height: 852, horizontalSizeClass: .compact)
        let narrowRegular = LayoutProposal(width: 480, height: 800, horizontalSizeClass: .regular)
        let regular = LayoutProposal(width: 700, height: 800, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: compact) == .stackedRegions)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: narrowRegular) == .stackedRegions)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: regular) == .arrangementSplit)
    }

    // MARK: - Sidebar alongside detail

    @Test("Sidebar sits beside the detail only when the container is wide enough")
    func sidebarAlongsideDetail() {
        let min = LayoutPolicy.minimumSidebarWorkspaceWidth
        #expect(LayoutPolicy.showsSidebarAlongsideDetail(containerWidth: min))
        #expect(LayoutPolicy.showsSidebarAlongsideDetail(containerWidth: 1_024))
        #expect(!LayoutPolicy.showsSidebarAlongsideDetail(containerWidth: min - 1))
        // Slim Stage Manager window and a Duo pane.
        #expect(!LayoutPolicy.showsSidebarAlongsideDetail(containerWidth: 540))
    }

    @Test("Compact never reports a sidebar beside the detail; unmeasured widths keep the default")
    func sidebarCompactAndUnmeasured() {
        #expect(!LayoutPolicy.showsSidebarAlongsideDetail(containerWidth: 1_000, horizontalSizeClass: .compact))
        #expect(LayoutPolicy.showsSidebarAlongsideDetail(containerWidth: 0))
        #expect(LayoutPolicy.showsSidebarAlongsideDetail(containerWidth: .infinity))
        #expect(LayoutPolicy.showsSidebarAlongsideDetail(containerWidth: .nan))
    }

    // MARK: - Representative displays

    @Test("Representative iPhone Duo and iPad proposals map to expected techniques")
    func representativeDisplays() {
        // Outer display / compact iPhone.
        let outer = LayoutProposal(
            width: 390,
            height: 844,
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular
        )
        #expect(LayoutPolicy.layoutMode(for: outer) == .compact)
        #expect(LayoutPolicy.foldTechnique(for: .navigationRows, in: outer) == .navigationSplitView)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: outer) == .singleColumn)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: outer) == .stackedRegions)

        // Inner display, book-like short pose.
        let innerBook = LayoutProposal(
            width: 1_000,
            height: 520,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular
        )
        #expect(LayoutPolicy.layoutMode(for: innerBook) == .split)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: innerBook) == .twoColumnReflow)
        #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: innerBook) == .arrangementSplit)

        // iPad mini portrait.
        let iPadMini = LayoutProposal(
            width: 744,
            height: 1_133,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular
        )
        #expect(LayoutPolicy.layoutMode(for: iPadMini) == .split)
        #expect(LayoutPolicy.cardColumnCount(for: iPadMini) == 2)

        // iPad Pro landscape.
        let iPadPro = LayoutProposal(
            width: 1_366,
            height: 1_024,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular
        )
        #expect(LayoutPolicy.workspaceColumnCount(for: iPadPro) == 2)
        #expect(LayoutPolicy.cardColumnCount(for: iPadPro) == 2)
        #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: iPadPro) == .twoColumnReflow)

        // Narrow Stage Manager / Split View window.
        let stageManager = LayoutProposal(
            width: 600,
            height: 700,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular
        )
        #expect(LayoutPolicy.layoutMode(for: stageManager) == .split)
        #expect(LayoutPolicy.cardColumnCount(for: stageManager) == 1)
    }
}
