import Foundation
import Testing
@testable import ShaleCore

@Suite("LayoutPolicy audit")
struct LayoutPolicyAuditTests {
    @Test("Shared thresholds preserve the existing workspace split width and ordering")
    func thresholds() {
        #expect(LayoutPolicy.minimumSplitWidth == 500)
        #expect(LayoutPolicy.minimumPeerSplitWidth == LayoutPolicy.minimumSplitWidth)
        #expect(LayoutPolicy.minimumTwoColumnWidth >= LayoutPolicy.minimumSplitWidth)
        #expect(LayoutPolicy.minimumTwoColumnWidth == 640)
    }

    @Test("Split decisions are monotonic in width for regular proposals")
    func monotonicRegularWidth() {
        var sawCompactSplit = false
        var sawTwoColumn = false
        for width in stride(from: CGFloat(0), through: 2_000, by: 10) {
            let proposal = LayoutProposal(width: width, height: 800, horizontalSizeClass: .regular)
            let split = LayoutPolicy.layoutMode(for: proposal) == .split
            let twoColumn = LayoutPolicy.reflowsIntoTwoColumns(for: proposal)
            if sawCompactSplit {
                #expect(split)
            }
            if sawTwoColumn {
                #expect(twoColumn)
            }
            sawCompactSplit = sawCompactSplit || split
            sawTwoColumn = sawTwoColumn || twoColumn
        }
        #expect(sawCompactSplit)
        #expect(sawTwoColumn)
    }

    @Test("Column counts stay within one or two and match the mode queries")
    func columnCounts() {
        for width in stride(from: CGFloat(-100), through: 2_000, by: 50) {
            for height in [CGFloat(0), 320, 640, 1_400] {
                for sizeClass in LayoutSizeClass.allCases {
                    let proposal = LayoutProposal(
                        width: width,
                        height: height,
                        horizontalSizeClass: sizeClass
                    )
                    let workspaceColumns = LayoutPolicy.workspaceColumnCount(for: proposal)
                    let cardColumns = LayoutPolicy.cardColumnCount(for: proposal)
                    #expect(workspaceColumns == 1 || workspaceColumns == 2)
                    #expect(cardColumns == 1 || cardColumns == 2)
                    #expect(
                        (workspaceColumns == 2)
                            == (LayoutPolicy.layoutMode(for: proposal) == .split)
                    )
                    #expect(
                        (cardColumns == 2)
                            == LayoutPolicy.reflowsIntoTwoColumns(for: proposal)
                    )
                    if cardColumns == 2 {
                        #expect(workspaceColumns == 2)
                        #expect(sizeClass == .regular)
                    }
                }
            }
        }
    }

    @Test("Non-finite and non-positive widths stay compact")
    func invalidWidths() {
        let widths: [CGFloat] = [-1_000, -0.5, 0, .nan, .infinity, -.infinity]
        for width in widths {
            for sizeClass in LayoutSizeClass.allCases {
                let proposal = LayoutProposal(width: width, height: 800, horizontalSizeClass: sizeClass)
                #expect(LayoutPolicy.layoutMode(for: proposal) == .compact)
                #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == false)
                #expect(LayoutPolicy.workspaceColumnCount(for: proposal) == 1)
                #expect(LayoutPolicy.cardColumnCount(for: proposal) == 1)
                #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) == .singleColumn)
                #expect(LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) == .stackedRegions)
            }
        }
    }

    @Test("Every structure has a defined technique that matches the independent query")
    func techniqueMatchesQueries() {
        let widths: [CGFloat] = [320, 499, 500, 639, 640, 744, 1_000, 1_366]
        for width in widths {
            for sizeClass in LayoutSizeClass.allCases {
                for accessibility in [false, true] {
                    let proposal = LayoutProposal(
                        width: width,
                        height: 800,
                        horizontalSizeClass: sizeClass,
                        usesAccessibilityTextSizes: accessibility
                    )
                    let split = LayoutPolicy.layoutMode(for: proposal) == .split
                    let twoColumn = LayoutPolicy.reflowsIntoTwoColumns(for: proposal)

                    #expect(
                        LayoutPolicy.foldTechnique(for: .navigationRows, in: proposal)
                            == .navigationSplitView
                    )
                    #expect(
                        LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal)
                            == (twoColumn ? .twoColumnReflow : .singleColumn)
                    )
                    #expect(
                        LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal)
                            == (split ? .arrangementSplit : .stackedRegions)
                    )
                    #expect(
                        LayoutPolicy.foldTechnique(for: .contentWithSupplementary, in: proposal)
                            == .inspector
                    )
                    #expect(
                        LayoutPolicy.foldTechnique(for: .customEdgeToEdgeChrome, in: proposal)
                            == .reservedRegions
                    )

                    if sizeClass == .compact {
                        #expect(!split)
                        #expect(!twoColumn)
                        #expect(
                            LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) != .twoColumnReflow
                        )
                        #expect(
                            LayoutPolicy.foldTechnique(for: .peerRegions, in: proposal) != .arrangementSplit
                        )
                    }
                }
            }
        }
    }

    @Test("Accessibility text sizes never allow two card columns")
    func accessibilityNeverTwoColumns() {
        for width in stride(from: CGFloat(0), through: 2_000, by: 40) {
            for sizeClass in LayoutSizeClass.allCases {
                let proposal = LayoutProposal(
                    width: width,
                    height: 800,
                    horizontalSizeClass: sizeClass,
                    usesAccessibilityTextSizes: true
                )
                #expect(LayoutPolicy.reflowsIntoTwoColumns(for: proposal) == false)
                #expect(LayoutPolicy.cardColumnCount(for: proposal) == 1)
                #expect(LayoutPolicy.foldTechnique(for: .scrollingCards, in: proposal) == .singleColumn)
            }
        }
    }

    @Test("Convenience overloads agree with LayoutProposal-based decisions")
    func convenienceOverloads() {
        for width in stride(from: CGFloat(200), through: 1_400, by: 20) {
            for sizeClass in LayoutSizeClass.allCases {
                for accessibility in [false, true] {
                    let proposal = LayoutProposal(
                        width: width,
                        height: 700,
                        horizontalSizeClass: sizeClass,
                        usesAccessibilityTextSizes: accessibility
                    )
                    #expect(
                        LayoutPolicy.showsSplitPanes(
                            availableWidth: width,
                            horizontalSizeClass: sizeClass
                        ) == (LayoutPolicy.layoutMode(for: proposal) == .split)
                    )
                    #expect(
                        LayoutPolicy.reflowsIntoTwoColumns(
                            availableWidth: width,
                            horizontalSizeClass: sizeClass,
                            usesAccessibilityTextSizes: accessibility
                        ) == LayoutPolicy.reflowsIntoTwoColumns(for: proposal)
                    )
                    for structure in ScreenStructure.allCases {
                        #expect(
                            LayoutPolicy.foldTechnique(
                                for: structure,
                                width: width,
                                height: 700,
                                horizontalSizeClass: sizeClass,
                                usesAccessibilityTextSizes: accessibility
                            ) == LayoutPolicy.foldTechnique(for: structure, in: proposal)
                        )
                    }
                }
            }
        }
    }

    @Test("All policy enums and values are Sendable")
    func policyTypesAreSendable() {
        func requireSendable<Value: Sendable>(_ value: Value) -> Value { value }

        let proposal = requireSendable(
            LayoutProposal(width: 800, height: 600, horizontalSizeClass: .regular)
        )
        let sizeClass = requireSendable(LayoutSizeClass.compact)
        let mode = requireSendable(LayoutMode.split)
        let structure = requireSendable(ScreenStructure.scrollingCards)
        let technique = requireSendable(FoldTechnique.twoColumnReflow)
        #expect(proposal.width == 800)
        #expect(sizeClass == .compact)
        #expect(mode == .split)
        #expect(structure == .scrollingCards)
        #expect(technique == .twoColumnReflow)

        // Default initializer keeps macOS-like callers on regular/regular, single column.
        let defaults = LayoutProposal(width: 800, height: 600)
        #expect(defaults.horizontalSizeClass == .regular)
        #expect(defaults.verticalSizeClass == .regular)
        #expect(defaults.usesAccessibilityTextSizes == false)
    }

    @Test("Decision order covers every structure and technique case exactly once")
    func exhaustiveTechniqueCoverage() {
        let regular = LayoutProposal(width: 1_200, height: 900, horizontalSizeClass: .regular)
        let compact = LayoutProposal(width: 393, height: 852, horizontalSizeClass: .compact)

        var regularTechniques: Set<FoldTechnique> = []
        var compactTechniques: Set<FoldTechnique> = []
        for structure in ScreenStructure.allCases {
            regularTechniques.insert(LayoutPolicy.foldTechnique(for: structure, in: regular))
            compactTechniques.insert(LayoutPolicy.foldTechnique(for: structure, in: compact))
        }

        #expect(
            regularTechniques == [
                .navigationSplitView, .twoColumnReflow, .arrangementSplit, .inspector, .reservedRegions
            ]
        )
        #expect(
            compactTechniques == [
                .navigationSplitView, .singleColumn, .stackedRegions, .inspector, .reservedRegions
            ]
        )
        #expect(ScreenStructure.allCases.count == 5)
        #expect(FoldTechnique.allCases.count == 7)
    }
}
