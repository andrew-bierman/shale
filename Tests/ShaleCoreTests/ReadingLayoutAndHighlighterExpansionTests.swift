import Foundation
import Testing
@testable import ShaleCore

@Suite("Adaptive Reading Layout, Stage Manager Policy & CodeFence Grammars")
struct ReadingLayoutAndHighlighterExpansionTests {
    // MARK: - EditorReadingLayout & Dynamic Type Typography

    @Test("Dynamic Type typography scales widen reading measure and line spacing monotonically")
    func typographyScaleMonotonicity() {
        var previousFont: CGFloat = 0
        var previousMeasure: CGFloat = 0
        var previousLeading: CGFloat = 0

        for scale in ReadingTypographyScale.allCases {
            #expect(scale.fontScaleFactor > previousFont)
            #expect(scale.measureMultiplier >= previousMeasure)
            #expect(scale.lineSpacingMultiplier >= previousLeading)
            previousFont = scale.fontScaleFactor
            previousMeasure = scale.measureMultiplier
            previousLeading = scale.lineSpacingMultiplier
        }

        #expect(ReadingTypographyScale.large.isAccessibilityCategory == false)
        #expect(ReadingTypographyScale.xxxLarge.isAccessibilityCategory == false)
        #expect(ReadingTypographyScale.accessibility1.isAccessibilityCategory == true)
        #expect(ReadingTypographyScale.accessibility5.isAccessibilityCategory == true)
    }

    @Test("Effective reading width adapts to base font size and Dynamic Type while keeping nil unconstrained")
    func effectiveMaxContentWidthScaling() {
        #expect(EditorReadingLayout.effectiveMaxContentWidth(baseMaxContentWidth: nil, baseFontSize: 20, typographyScale: .xxLarge) == nil)
        #expect(EditorReadingLayout.effectiveMaxContentWidth(baseMaxContentWidth: 0) == nil)
        #expect(EditorReadingLayout.effectiveMaxContentWidth(baseMaxContentWidth: -680) == nil)
        #expect(EditorReadingLayout.effectiveMaxContentWidth(baseMaxContentWidth: .nan) == nil)

        // Default 16pt at .large keeps exact configured measure.
        #expect(EditorReadingLayout.effectiveMaxContentWidth(baseMaxContentWidth: 680, baseFontSize: 16, typographyScale: .large) == 680)

        // 20pt base font (1.25x) at .xxLarge (1.12x) widens 680pt -> 952pt so line character count stays comfortable.
        #expect(EditorReadingLayout.effectiveMaxContentWidth(baseMaxContentWidth: 680, baseFontSize: 20, typographyScale: .xxLarge) == 952)

        // Accessibility sizes expand further without overflowing finite bounds.
        let axWidth = EditorReadingLayout.effectiveMaxContentWidth(baseMaxContentWidth: 680, baseFontSize: 16, typographyScale: .accessibility3)
        #expect(axWidth == 979)
    }

    @Test("Adaptive content padding compacts oversized margins in narrow Split View and Stage Manager panes")
    func adaptivePaddingInMultitaskingPanes() {
        // 1/3 Split View / Slide Over (320pt): 32pt desktop padding compacts to 14pt.
        #expect(EditorReadingLayout.adaptiveContentPadding(viewportWidth: 320, configuredPadding: 32, isMultitaskingPane: true) == 14)
        // Narrow Stage Manager split pane (520pt): 32pt compacts to 23pt when multitasking, stays 32pt when standalone.
        #expect(EditorReadingLayout.adaptiveContentPadding(viewportWidth: 520, configuredPadding: 32, isMultitaskingPane: true) == 23)
        #expect(EditorReadingLayout.adaptiveContentPadding(viewportWidth: 520, configuredPadding: 32, isMultitaskingPane: false) == 32)
        // Already-tight padding (10pt) is never expanded.
        #expect(EditorReadingLayout.adaptiveContentPadding(viewportWidth: 320, configuredPadding: 10, isMultitaskingPane: true) == 10)
    }

    @Test("Full adaptive reading metrics stay finite and balanced across viewports and hostile inputs")
    func adaptiveReadingMetricsResolution() {
        let wideMac = EditorReadingLayout.metrics(
            viewportWidth: 1440,
            contentPadding: 24,
            maxContentWidth: 720,
            baseFontSize: 16,
            typographyScale: .large
        )
        #expect(wideMac.effectiveMaxContentWidth == 720)
        #expect(wideMac.horizontalInset == 360)
        #expect(wideMac.renderedContentWidth == 720)
        #expect(wideMac.scaledFontSize == 16.0)
        #expect(wideMac.lineSpacing == 3.5)
        #expect(wideMac.paragraphSpacing == 12)

        let narrowStage = EditorReadingLayout.metrics(
            viewportWidth: 375,
            contentPadding: 28,
            maxContentWidth: 720,
            baseFontSize: 17,
            typographyScale: .accessibility2,
            isMultitaskingPane: true
        )
        #expect(narrowStage.horizontalInset == 16)
        #expect(narrowStage.renderedContentWidth == 343)
        #expect(narrowStage.scaledFontSize == 29.9)
        #expect(narrowStage.paragraphSpacing == 27)

        let invalid = EditorReadingLayout.metrics(
            viewportWidth: .nan,
            contentPadding: -10,
            maxContentWidth: .infinity,
            baseFontSize: .nan,
            typographyScale: .large
        )
        #expect(invalid.horizontalInset == 0)
        #expect(invalid.renderedContentWidth == 0)
        #expect(invalid.effectiveMaxContentWidth == nil)
        #expect(invalid.scaledFontSize == 16)
    }

    // MARK: - LayoutPolicy Stage Manager & Split View Tiers

    @Test("Stage Manager and Split View proposals map to deterministic window tiers and pane allocations")
    func stageManagerWindowTiersAndAllocations() {
        // Compact iPhone
        let phone = LayoutProposal(width: 393, height: 852, horizontalSizeClass: .compact)
        #expect(LayoutPolicy.windowTier(for: phone) == .compact)
        let phoneAlloc = LayoutPolicy.splitWorkspaceAllocation(for: phone)
        #expect(phoneAlloc.showsSidebar == false)
        #expect(phoneAlloc.paneCount == 1)
        #expect(phoneAlloc.primaryPaneWidth == 393)

        // iPad 1/3 Split View (regular size class in narrow 375pt container, or Slide Over)
        let narrowSplit = LayoutProposal(width: 420, height: 1024, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.windowTier(for: narrowSplit) == .narrowMultitasking)
        let narrowAlloc = LayoutPolicy.splitWorkspaceAllocation(for: narrowSplit)
        #expect(narrowAlloc.showsSidebar == false)
        #expect(narrowAlloc.paneCount == 1)
        #expect(narrowAlloc.primaryPaneWidth == 420)

        // Stage Manager 620pt window: fits 2 split panes, sheds persistent sidebar so neither pane is crushed.
        let stageSplit = LayoutProposal(width: 620, height: 820, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.windowTier(for: stageSplit) == .stageManagerSplit)
        #expect(LayoutPolicy.showsThreeColumnWorkspace(for: stageSplit) == false)
        let stageAlloc = LayoutPolicy.splitWorkspaceAllocation(for: stageSplit, prefersSidebar: true, prefersSplitPanes: true, dividerWidth: 2)
        #expect(stageAlloc.showsSidebar == false)
        #expect(stageAlloc.paneCount == 2)
        #expect(stageAlloc.primaryPaneWidth == 309)
        #expect(stageAlloc.secondaryPaneWidth == 309)

        // Regular 820pt iPad portrait: shows sidebar + 1 detail pane when split preview is off,
        // or 2 generous split panes (shedding permanent sidebar) when split preview is on.
        let iPadPortrait = LayoutProposal(width: 820, height: 1180, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.windowTier(for: iPadPortrait) == .regularWorkspace)
        let singleWithSidebar = LayoutPolicy.splitWorkspaceAllocation(for: iPadPortrait, prefersSidebar: true, prefersSplitPanes: false, dividerWidth: 1)
        #expect(singleWithSidebar.showsSidebar == true)
        #expect(singleWithSidebar.sidebarWidth == 240)
        #expect(singleWithSidebar.paneCount == 1)
        #expect(singleWithSidebar.primaryPaneWidth == 579)

        let splitWithoutSidebar = LayoutPolicy.splitWorkspaceAllocation(for: iPadPortrait, prefersSidebar: true, prefersSplitPanes: true, dividerWidth: 2)
        #expect(splitWithoutSidebar.showsSidebar == false)
        #expect(splitWithoutSidebar.paneCount == 2)
        #expect(splitWithoutSidebar.primaryPaneWidth == 409)
        #expect(splitWithoutSidebar.secondaryPaneWidth == 409)

        // Expanded 1366pt iPad Pro 13" landscape / Mac desktop: full 3-column workspace (sidebar + editor + preview).
        let iPadProLandscape = LayoutProposal(width: 1366, height: 1024, horizontalSizeClass: .regular)
        #expect(LayoutPolicy.windowTier(for: iPadProLandscape) == .expandedWorkspace)
        #expect(LayoutPolicy.showsThreeColumnWorkspace(for: iPadProLandscape) == true)
        let threeCol = LayoutPolicy.splitWorkspaceAllocation(for: iPadProLandscape, prefersSidebar: true, prefersSplitPanes: true, dividerWidth: 1)
        #expect(threeCol.showsSidebar == true)
        #expect(threeCol.sidebarWidth == 240)
        #expect(threeCol.paneCount == 2)
        #expect(threeCol.primaryPaneWidth == 562)
        #expect(threeCol.secondaryPaneWidth == 562)

        // Accessibility Dynamic Type at 1366pt sheds 3-column density so the two split panes get full measure.
        let axLandscape = LayoutProposal(
            width: 1366,
            height: 1024,
            horizontalSizeClass: .regular,
            usesAccessibilityTextSizes: true
        )
        #expect(LayoutPolicy.showsThreeColumnWorkspace(for: axLandscape) == false)
        let axAlloc = LayoutPolicy.splitWorkspaceAllocation(for: axLandscape, prefersSidebar: true, prefersSplitPanes: true, dividerWidth: 2)
        #expect(axAlloc.showsSidebar == false)
        #expect(axAlloc.paneCount == 2)
        #expect(axAlloc.primaryPaneWidth == 682)

        // Accessibility Dynamic Type in a narrow 620pt Stage Manager window collapses to 1 readable column.
        let axStage = LayoutProposal(
            width: 620,
            height: 820,
            horizontalSizeClass: .regular,
            usesAccessibilityTextSizes: true
        )
        let axStageAlloc = LayoutPolicy.splitWorkspaceAllocation(for: axStage, prefersSidebar: true, prefersSplitPanes: true)
        #expect(axStageAlloc.paneCount == 1)
        #expect(axStageAlloc.showsSidebar == false)
    }

    // MARK: - CodeFenceLanguage, CodeFenceInfo & Rust/Go/SQL/TOML/YAML/Diff/TSX Highlighting

    @Test("Rust, Go, SQL, TOML, YAML, Diff, and TSX dialects resolve grammar, display label, and aliases")
    func targetGrammarsAndDialectLabels() {
        let cases: [(tag: String, expected: CodeFenceLanguage, grammar: String, label: String)] = [
            ("rust", .rust, "rust", "Rust"),
            ("rust-lang", .rust, "rust", "Rust"),
            ("go", .go, "go", "Go"),
            ("golang", .go, "go", "Go"),
            ("sql", .sql, "sql", "SQL"),
            ("postgresql", .sql, "sql", "PostgreSQL"),
            ("plpgsql", .sql, "sql", "PL/pgSQL"),
            ("duckdb", .sql, "sql", "DuckDB"),
            ("toml", .toml, "ini", "TOML"),
            ("cargo-toml", .toml, "ini", "TOML"),
            ("ini", .toml, "ini", "INI"),
            ("yaml", .yaml, "yaml", "YAML"),
            ("github-actions", .yaml, "yaml", "YAML"),
            ("diff", .diff, "diff", "Diff"),
            ("udiff", .diff, "diff", "Diff"),
            ("patch", .diff, "diff", "Patch"),
            ("tsx", .typescript, "typescript", "TSX"),
            ("typescriptreact", .typescript, "typescript", "TSX"),
            ("jsx", .javascript, "javascript", "JSX"),
            ("javascriptreact", .javascript, "javascript", "JSX")
        ]

        for entry in cases {
            let lang = CodeFenceLanguage(fenceTag: entry.tag)
            #expect(lang == entry.expected, "Tag \(entry.tag)")
            #expect(lang?.highlightGrammar == entry.grammar, "Grammar \(entry.tag)")
            #expect(CodeFenceLanguage.displayName(forFenceTag: entry.tag) == entry.label, "Label \(entry.tag)")
            #expect(entry.expected.supportedAliases.contains(entry.tag.lowercased()))
        }
    }

    @Test("CodeFenceInfo parses language tags, titles, and bounded line highlight ranges")
    func codeFenceInfoParsing() {
        let tsxInfo = CodeFenceInfo.parse(#"tsx {1,3-5, 9} title="Counter.tsx""#)
        #expect(tsxInfo.language == .typescript)
        #expect(tsxInfo.rawTag == "tsx")
        #expect(tsxInfo.displayLabel == "TSX")
        #expect(tsxInfo.title == "Counter.tsx")
        #expect(Array(tsxInfo.highlightedLines) == [1, 3, 4, 5, 9])

        let rustInfo = CodeFenceInfo.parse("rust,hl_lines=\"2-4\" filename='src/lib.rs'")
        #expect(rustInfo.language == .rust)
        #expect(rustInfo.displayLabel == "Rust")
        #expect(rustInfo.title == "src/lib.rs")
        #expect(Array(rustInfo.highlightedLines) == [2, 3, 4])

        // Pathological line ranges clamp cleanly to maxHighlightedLineNumber.
        let clamped = CodeFenceInfo.parse("sql {999999-1000005}")
        #expect(clamped.language == .sql)
        #expect(Array(clamped.highlightedLines) == [CodeFenceInfo.maxHighlightedLineNumber])

        let empty = CodeFenceInfo.parse("   ")
        #expect(empty.language == nil)
        #expect(empty.rawTag == nil)
        #expect(empty.title == nil)
        #expect(empty.highlightedLines.isEmpty)
    }

    @Test("CodeFenceHighlighter styles Rust, Go, SQL, TOML, YAML, Diff, and TSX snippets and guards oversized payloads")
    func highlightsTargetLanguagesAndGuardsLargePayloads() async throws {
        let samples: [(tag: String, code: String)] = [
            ("rust", "pub struct Config<'a> {\n    pub name: &'a str,\n    pub port: u16,\n}\n"),
            ("go", "package server\n\nfunc Listen(port int) error {\n    return nil\n}\n"),
            ("postgresql", "SELECT u.id, COUNT(*) AS total FROM users u WHERE u.active = TRUE GROUP BY u.id;\n"),
            ("toml", "[package]\nname = \"shale\"\nedition = \"2024\"\nretries = 3\n"),
            ("yaml", "name: CI\non:\n  push:\n    branches: [main]\n"),
            ("diff", "@@ -10,3 +10,3 @@\n-let oldMeasure = 640\n+let newMeasure = 680\n"),
            ("tsx", "export function Badge({ count }: { count: number }) {\n  return <span className=\"pill\">{count}</span>;\n}\n")
        ]

        let highlighter = CodeFenceHighlighter()
        for sample in samples {
            let light = await highlighter.highlight(sample.code, fenceTag: sample.tag, appearance: .light)
            let dark = await highlighter.highlight(sample.code, fenceTag: sample.tag, appearance: .dark)
            #expect(light.source == sample.code)
            #expect(dark.source == sample.code)
            #if os(macOS)
            let lightText = try #require(light.styledText, "Expected styled output for \(sample.tag)")
            let darkText = try #require(dark.styledText, "Expected dark styled output for \(sample.tag)")
            #expect(String(lightText.characters) == sample.code)
            #expect(String(darkText.characters) == sample.code)
            let colors = lightText.runs.compactMap { $0.appKit.foregroundColor }
            #expect(Set(colors).count > 1, "Expected multi-token coloring for \(sample.tag)")
            #expect(lightText != darkText)
            #endif
        }

        // Oversized fence skips JS highlighting immediately and preserves exact plain text.
        let cappedHighlighter = CodeFenceHighlighter(maxHighlightableUTF8Bytes: 32)
        let bigRust = String(repeating: "fn item() -> usize { 42 }\n", count: 10)
        let fallback = await cappedHighlighter.highlight(bigRust, fenceTag: "rust", appearance: .dark)
        #expect(fallback.source == bigRust)
        #expect(fallback.styledText == nil)
        #expect(fallback.backgroundColor == nil)
    }
}
