# Shale Accessibility & Liquid Glass Architecture Guide

This guide documents Shale's current implementation and target architecture for **Liquid Glass** (iOS 26 / iPadOS 26 / macOS 26+), **iPhone Duo & foldable / large-display split views**, **VoiceOver Markdown navigation**, **Dynamic Type scaling**, **keyboard shortcuts**, and **Mermaid diagram accessibility**. All references map directly to the live codebase in `App/` and `Sources/ShaleCore/`.

---

## 1. Liquid Glass Architecture (iOS 26 / iPadOS 26 / macOS 26+)

### 1.1 Core Glass Primitives

Shale centralizes glass styling in [Sources/ShaleCore/ShaleGlassSurface.swift](../Sources/ShaleCore/ShaleGlassSurface.swift):

- **`ShaleGlassSurfaceModifier` / `.shaleGlassSurface(in:interactive:tint:)`**:
  - Gates `.glassEffect(resolvedGlass, in: shape)` behind `#if compiler(>=6.2)` and `#available(iOS 26.0, macOS 26.0, *)` AND `!reduceTransparency`.
  - Composes only valid `Glass` APIs: starts from `.regular`, optionally applies `.tint(tint)` (never the non-existent `.prominent`), and applies `.interactive()` strictly on user-interactable surfaces.
  - Falls back to `.background(.regularMaterial, in: shape)` (plus `tint.opacity(0.14)` when tinted) on macOS 15, iOS 18, older SDK toolchains, or whenever **Reduce Transparency** is enabled.
- **`ShaleGlassContainer` (`GlassEffectContainer`)**:
  - Wraps sibling glass elements with matching `spacing` so neighboring surfaces share a single sampling region (**glass cannot sample other glass**; adjacent ungrouped `.glassEffect` views produce inconsistent refraction).
- **Modifier Order Rule:** Always apply typography, foreground styles, padding, and frame sizing *before* `.shaleGlassSurface(...)`.

### 1.2 Surface-by-Surface Inventory & Guidance

| Surface | Implementation | Liquid Glass & Chrome Guidance |
| --- | --- | --- |
| **Outline Sidebar (`OutlineSidebarList`)** | [App/ContentViewChromeViews.swift](../App/ContentViewChromeViews.swift) (`L4-L27`), hosted in `NavigationSplitView` at [App/ContentView.swift](../App/ContentView.swift) (`L724-L742`) | Uses `.scrollContentBackground(.hidden)` so the system sidebar Liquid Glass pocket shines through automatically on iOS 26 / iPadOS 26 / macOS 26. Never paint an opaque custom background over the sidebar list; keep row selection translucent (`Color.accentColor.opacity(0.16)`). On iOS 26+, `.toolbar(removing: .sidebarToggle)` prevents the disappearing system toggle bug while the detail toolbar provides `sidebarToolbarButton`. |
| **iOS More Actions & Adaptive Overflow (`IOSMoreActionsMenuContent`)** | [App/ContentViewChromeViews.swift](../App/ContentViewChromeViews.swift) (`L30-L96`), wired in [App/ContentView.swift](../App/ContentView.swift) (`L967-L982`) | On iOS 27+, wraps `IOSMoreActionsMenuContent` inside `ToolbarOverflowMenu` so secondary actions automatically join the system glass overflow menu while high-priority items (`iosOutlineToggleToolbarItem`, `InlineFormatMenu`) carry `.visibilityPriority(.high)` and critical status controls (`conflictMenu`, `exitZenButton`) pin to `.topBarPinnedTrailing`. On iOS 18–26, falls back cleanly to a `.primaryAction` `Menu` (`ellipsis.circle`). Keep monochrome SF Symbols inside toolbar items; reserve `.tint(...)` for semantic warnings (external conflict badge). |
| **Floating Preview & Editor Toolbars** | [App/ContentView.swift](../App/ContentView.swift) (`L804-L1084`), [App/ContentViewToolbarViews.swift](../App/ContentViewToolbarViews.swift) (`MacModePicker`, `MacMoreActionsMenu`), [App/InlineRichDrawer.swift](../App/InlineRichDrawer.swift) (`L115-L150`) | On macOS 26+, `OutlinePreview.nativeTopScrollEdgeStyle(_:)` ([App/OutlinePreview.swift](../App/OutlinePreview.swift) `L274-L290`) maps `TitleBarStyle.softBlur` → `.scrollEdgeEffectStyle(.soft, for: .top)`, `.frosted`/`.solid` → `.hard`, and `.transparent` → `.automatic`. `shaleTitleBarStyle(...)` removes manual `.regularMaterial` toolbar backdrops on macOS 26+ (`.automatic` visibility) so the system scroll-edge blur never clashes with custom darkening layers. When adding floating pill toolbars (e.g., an inline formatting bar over Preview/Inline), wrap sibling buttons in `ShaleGlassContainer(spacing: 8)` and apply `.shaleGlassSurface(in: .capsule, interactive: true)` only to interactive buttons. |
| **Preview Content Cards (Code Blocks, Alerts, Mermaid, Rich Drawer)** | [App/ShaleCodeBlockStyle.swift](../App/ShaleCodeBlockStyle.swift) (`L65`), [App/OutlinePreview.swift](../App/OutlinePreview.swift) (`L173`, `L217`), [App/InlineRichDrawer.swift](../App/InlineRichDrawer.swift) (`L50`) | Uses non-interactive `.shaleGlassSurface(in: RoundedRectangle(cornerRadius: 10..12, style: .continuous))` with a subtle `1 pt` `.separator` stroke border. Note: avoid stacking nested `.shaleGlassSurface` cards inside another glass surface (e.g., inside `InlineRichDrawer`, individual `MermaidView` blocks intentionally use `.quaternary.opacity(0.25)` rather than nested `.glassEffect`). |
| **macOS Floating & Translucent Window** | [App/FloatingWindowModifier.swift](../App/FloatingWindowModifier.swift) (`VisualEffectBackdrop`, `FloatingWindowAccessor`) | Uses `NSVisualEffectView` (`.behindWindow`, `.hudWindow` / `.sidebar` / `.popover`) paired with `.containerBackground(.clear, for: .window)` when `windowTransparency > 0.01` or `isFloating && translucentWhenFloating`. **Audit gap:** `VisualEffectBackdrop` does not currently observe `@Environment(\.accessibilityReduceTransparency)`; when Reduce Transparency is enabled, force an opaque `palette.surface` (or `Color(nsColor: .windowBackgroundColor)`) and `window.isOpaque = true` to honor the system preference. |
| **Sheets (Settings, Command Palette, Compact Outline, Compact Find)** | [App/ContentView.swift](../App/ContentView.swift) (`L622-L625`, `L645-L652`, `L753-L780`, `L1142-L1154`), [App/DocumentCommandPalette.swift](../App/DocumentCommandPalette.swift) | Omits custom `presentationBackground(_:)` so iOS 26 partial-height and form sheets inherit native Liquid Glass sheet chrome. Applies `.disablingVerticalToolbar()` on single-action or search-bar sheets (`Outline`, `Settings`, `Command Palette`) on iOS 27.1+. |

---

## 2. iPhone Duo, Foldable & Large-Display Split Views

Shale's adaptive layout engine lives in [Sources/ShaleCore/LayoutPolicy.swift](../Sources/ShaleCore/LayoutPolicy.swift) and is pure, proposal-driven Swift (zero device-model or orientation checks):

### 2.1 Proposal-Driven Breakpoints

| Constant / Helper | Value / Rule | Behavior in `ContentView` |
| --- | --- | --- |
| `LayoutPolicy.minimumSplitWidth` | `500 pt` (requires `.regular` horizontal size class) | Controls `canShowBothPanes`: Split mode (`⌘3`) shows Editor + Preview side by side only when `detailWidth >= 500` in regular width; narrow/compact contexts automatically downgrade Split to Edit without losing the user's preferred `viewMode`. |
| `LayoutPolicy.minimumSidebarWorkspaceWidth` | `700 pt` (`containerWidth`) | Controls `sidebarFitsAlongsideDetail`: narrow regular-width containers (e.g., an iPhone Duo pane or slim Stage Manager window `< 700 pt`) default `columnVisibility` to `.detailOnly` so the document keeps full reading measure while the Outline remains one tap away via `sidebarToolbarButton`. |
| `LayoutPolicy.minimumTwoColumnWidth` | `640 pt` + `!usesAccessibilityTextSizes` | Governs two-column reflow for card grids (e.g., future template gallery / document cards), collapsing to one column automatically at Accessibility Dynamic Type sizes. |
| `LayoutPolicy.foldTechnique(for:in:)` | Mirrors Apple's 5-step Duo decision order | `navigationRows` → `.navigationSplitView`; `scrollingCards` → `.twoColumnReflow` / `.singleColumn`; `peerRegions` → `.arrangementSplit` / `.stackedRegions`; `contentWithSupplementary` → `.inspector`; `customEdgeToEdgeChrome` → `.reservedRegions`. |

### 2.2 Continuity & Container Rules

1. **Unfold / Refold Continuity:** `ContentView` observes `horizontalSizeClass` ([App/ContentView.swift](../App/ContentView.swift) `L749-L752`) and automatically dismisses `showCompactOutline` when unfolding into regular width so the persistent `NavigationSplitView` sidebar takes over seamlessly without stacked duplicate outlines.
2. **Inspector Attachment:** Find & Replace (`findInspector`) is attached to the `NavigationStack` wrapper (`iosDetailContent` / `macDetailContent`), **never** inside a pushed screen, matching iOS 27.1 Duo inspector rules; in compact width, `findPresented(inSheet:)` transitions Find to a height-bounded `.sheet` (`compactFindHeight`: `180 pt` compact vertical / `200 pt` regular vertical) with `presentationBackgroundInteraction(.enabled)` and `findSheetInset` bottom padding so matches remain visible above the keyboard.
3. **Vertical Bar Eligibility (iOS 27.1+):** Multi-segment mode pickers (`.compactIcons`, `.segmented`, `.menu`) mark `.axisBehavior(.horizontalOnly)` (`modePickerRequiresHorizontalBar`), while single-symbol `.toggle` and `Outline`/`Sidebar` buttons remain eligible to relocate into an adaptive vertical bar on iPhone Duo.
4. **Hinge Discipline:** Never drive layout geometry from `onHingeChange`. Keep `onHingeChange` strictly for optional subtle visual effects (behind `#available(iOS 27.1, *)`) and drive all split/reflow decisions from `LayoutProposal` and size classes.

---

## 3. Reduce Transparency, Reduce Motion & Contrast Fallbacks

| Accessibility Setting | Current Coverage | Required Invariants & Next Improvements |
| --- | --- | --- |
| **Reduce Transparency** (`\.accessibilityReduceTransparency`) | Handled in `ShaleGlassSurfaceModifier` ([Sources/ShaleCore/ShaleGlassSurface.swift](../Sources/ShaleCore/ShaleGlassSurface.swift) `L8, L18`), falling back to `.regularMaterial`. | 1) Upgrade fallback under `reduceTransparency == true` from translucent `.regularMaterial` to an opaque semantic fill (`Color(uiColor: .secondarySystemBackground)` / `Color(nsColor: .controlBackgroundColor)`) with a crisp `1 pt` `.separator` border so zero bleed-through occurs. 2) Propagate `reduceTransparency` into `ContentView.effectiveTransparency` so macOS floating/translucent windows render opaque (`isWindowTransparent == false`) when Reduce Transparency is on. |
| **Reduce Motion** (`\.accessibilityReduceMotion`) | Respected in `ContentView.toggleSidebarAction` (`L477`, `L493`), `OutlinePreview` section collapse (`L50`), and `ShaleGitHubCodeBlockStyle` Copy state (`L28`, `L35`). | 1) Gate `window.setFrame(..., animate: !reduceMotion)` in `FloatingWindowAccessor` (`snapTopRightRequest`, [App/FloatingWindowModifier.swift](../App/FloatingWindowModifier.swift) `L169`). 2) Avoid animated `ScrollViewProxy.scrollTo` jumps in `OutlinePreview.task(id: token)` when `reduceMotion` is active. |
| **Increase Contrast** (`\.colorSchemeContrast`) | Respected in `ShaleTheme.palette(dark:highContrast:)` ([App/EditorPalette.swift](../App/EditorPalette.swift) `L31, L78-L88`), snapping foreground text to pure `#000000`/`#FFFFFF` and strengthening focus color. | Pair `contrast == .increased` with higher-opacity borders (`0.8` instead of `0.35`–`0.45`) on `ShaleGitHubCodeBlockStyle`, `alertCard`, and `MermaidView` containers in [App/OutlinePreview.swift](../App/OutlinePreview.swift). |

---

## 4. VoiceOver Accessibility & Custom Markdown Rotors

### 4.1 Existing VoiceOver Foundations

- **Find & Replace announcements:** `DocumentFindForm` ([App/DocumentFind.swift](../App/DocumentFind.swift) `L176-L178`) posts `AccessibilityNotification.Announcement(status)` on match-count changes; `ContentView.replace` ([App/ContentView.swift](../App/ContentView.swift) `L1297`) announces `"Replaced 1 match"` / `"Replaced N matches"`.
- **Outline & Section Controls:** `OutlineSidebarList` marks the active heading with `.accessibilityAddTraits(.isSelected)`. `OutlinePreview` names each collapse chevron dynamically (`"Expand <heading>"` / `"Collapse <heading>"`, `L124-L127`) and sizes iOS tap targets to `44 × 44 pt` (`L65`, `L142`, and `ShaleCodeBlockStyle.swift:42`).
- **Task Lists:** Interactive checkboxes expose `.accessibilityLabel("Completed task" / "Incomplete task")` and `.accessibilityValue(row.text)` ([App/OutlinePreview.swift](../App/OutlinePreview.swift) `L148-L150`).

### 4.2 Target Custom Rotor Architecture for `OutlinePreview`

Attach SwiftUI `.accessibilityRotor(...)` modifiers directly to the outer `ScrollView` in [App/OutlinePreview.swift](../App/OutlinePreview.swift), keyed off `PreviewSegmenter.sections(markdown:headings:)` and `OutlineParser.parse(markdown)`:

1. **Headings Rotor (`.accessibilityRotor(.headings)`):**
   - Uses the system `.headings` rotor so VoiceOver users navigate with the standard Headings gesture rather than learning a custom rotor name.
   - Emits an `AccessibilityRotorEntry` for every `OutlineHeading` with label `"Heading level \(heading.level): \(heading.title)"`, targeting `section.anchorID` (`heading.id`).
   - Expanding a collapsed section before focusing ensures jumping to a heading inside a folded section never lands on hidden content.
2. **Code Blocks Rotor (`.accessibilityRotor("Code Blocks")`):**
   - Iterates parsed fenced code blocks (preserving stable `blockID`s across edits) and emits entries labeled `"\(language ?? "Plain text") code block, \(lineCount) lines"`.
   - Attach `.accessibilityAction(named: "Copy Code")` directly on `ShaleGitHubCodeBlockStyle` so VoiceOver users can copy code without navigating to the header button.
3. **Tables Rotor (`.accessibilityRotor("Tables")`):**
   - Extracts table ranges via `MarkdownExportDocument` / `swift-markdown` AST (`Table` nodes) and labels each entry `"Table: \(columnCount) columns, \(rowCount) rows — \(firstHeaderTitles)"`.
   - Where `Textual` renders a GFM table, wrap table metadata with `.accessibilityElement(children: .contain)` and expose column-header announcements so VoiceOver reads header context alongside cell values.
4. **Tasks Rotor (`.accessibilityRotor("Tasks")`):**
   - Lists every `.taskList` row with `"\(row.isChecked ? "Completed" : "Incomplete"): \(row.text)"` and adds a custom `.accessibilityAction(named: row.isChecked ? "Mark Incomplete" : "Mark Complete")` when `isEditable` is true.
5. **Callouts & Diagrams Rotor (`.accessibilityRotor("Callouts & Diagrams")`):**
   - Exposes every `GitHubAlert` (`"\(alert.kind.displayTitle) callout"`) and `MermaidView` diagram (see Section 7).

---

## 5. Dynamic Type Typography Scale

### 5.1 Current Audit Findings

- **iOS Source Editor (`App/SourceEditor.swift:301,320`):** Correctly scales monospace text with `UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: fontSize, weight: .regular))` and respects user `fontSize`.
- **Preview & Task Lists (`App/OutlinePreview.swift:140,154,209,260,268`):** Currently uses `.font(.system(size: fontSize))` with raw point sizes (`12...22 pt` from `ShaleSettings`), which **does not** scale with the user's Dynamic Type `contentSizeCategory` / `dynamicTypeSize`!
- **Outline Sidebar (`App/ContentViewChromeViews.swift:14-15`):** Uses dynamic `.headline` / `.body` fonts (good), but uses fixed `CGFloat(heading.level - 1) * 12` indentation, which can crush text at `AX3`–`AX5`.

### 5.2 Target Typography & Spacing Scale

1. **Relative Scaling for User Font Size:**
   - Bridge user-chosen `editorFontSize` (`12...22 pt`) through `@ScaledMetric(relativeTo: .body)` or `UIFontMetrics(forTextStyle: .body).scaledValue(for: editorFontSize)` (clamped on macOS where Dynamic Type is not system-driven, full range on iOS/iPadOS):
     ```swift
     @ScaledMetric(relativeTo: .body) private var scaledBaseSize: CGFloat = 15
     ```
     When the user sets `editorFontSize != 15`, compute `let effectiveSize = scaledBaseSize * (editorFontSize / 15.0)` so both the in-app slider and system Dynamic Type compose multiplicatively without overriding accessibility sizes.
2. **Heading Hierarchy Ratios (Relative to Effective Body Size):**
   - `H1`: `1.75×` (bold), `H2`: `1.45×` (semibold), `H3`: `1.25×` (semibold), `H4`: `1.10×` (semibold), `H5`: `1.00×` (semibold), `H6`: `0.95×` (semibold, `.secondary`).
   - Inline code & fenced code blocks: `0.90×` monospaced (avoid shrinking below `12 pt` even at compact sizes).
3. **Adaptive Indentation & Layout Clamping:**
   - Replace raw `12 pt` outline indentation and `18 pt` nested task indentation with `@ScaledMetric(relativeTo: .body)` capped at `min(level - 1, 3)` when `dynamicTypeSize.isAccessibilitySize` so `AX5` headings and nested lists keep legible line lengths.
   - Pass `usesAccessibilityTextSizes: dynamicTypeSize.isAccessibilitySize` into `LayoutProposal` ([Sources/ShaleCore/LayoutPolicy.swift](../Sources/ShaleCore/LayoutPolicy.swift) `L22`) so card grids and dense split controls automatically linearize into single columns.

---

## 6. Keyboard Shortcuts & Focus Architecture

### 6.1 Complete Shortcut Matrix

All scene-level shortcuts are isolated in `ShaleCommands` ([App/ShaleApp.swift](../App/ShaleApp.swift) `L40-L258`) rather than on `ShaleApp` to prevent the `@FocusedValue` macOS re-evaluation hang documented in issue #82.

| Category | Shortcut | Command | Platform | Source |
| --- | --- | --- | --- | --- |
| **File** | `⌘O` | Open… | iOS / iPadOS (macOS native) | `ShaleApp.swift:87` |
| **File** | `⌘S` | Save | iOS / iPadOS (macOS native) | `ShaleApp.swift:94` |
| **File** | `⌘P` | Print… | macOS, iOS / iPadOS | `ShaleApp.swift:101` |
| **File** | `⇧⌘R` | Reload Config | macOS | `ShaleApp.swift:80` |
| **View** | `⌘1` / `⌘2` / `⌘3` / `⌘4` | Preview / Edit / Split / Inline | All | `ShaleApp.swift:120-138` |
| **View** | `⌥⌘S` | Toggle Outline Sidebar | All | `ShaleApp.swift:175` |
| **View** | `⇧⌘P` | Command Palette… | All | `ShaleApp.swift:192` |
| **View** | `⌥⌘[` / `⌥⌘]` | Fold/Collapse · Unfold/Expand All | All | `ShaleApp.swift:200,211` |
| **View** | `Esc` | Exit Zen Mode | All (hidden focus-safe button) | `ContentView.swift:1423` |
| **Window** | `⌥⌘F` | Float Above Windows | macOS | `ShaleApp.swift:156` |
| **Window** | `⌥⌘R` | Snap to Top-Right | macOS | `ShaleApp.swift:162` |
| **Window** | `⌥⌘B` | Toggle Title Bar (Pure Canvas) | macOS | `ShaleApp.swift:168` |
| **Find** | `⌘F` | Find & Replace… | All (+ iPadOS view fallback) | `ShaleApp.swift:110,184`, `ContentView.swift:428` |
| **Find** | `⌘G` / `⇧⌘G` | Find Next / Find Previous | All | `ShaleApp.swift:61,64`, `DocumentFind.swift:182,185` |
| **Format (Inline)** | `⌘B` / `⌘I` / `⇧⌘X` | Bold / Italic / Strikethrough | All | `ShaleApp.swift:217-223` |
| **Format (Inline)** | `⌘E` / `⌘K` / `⇧⌘B` | Inline Code / Link / Quote | All | `ShaleApp.swift:226-232` |
| **Format (Inline)** | `⌥⌘1` / `⌥⌘2` / `⌥⌘3` / `⌥⌘0` | Heading 1–3 / Plain Text | All | `ShaleApp.swift:238-247` |
| **Format (Inline)** | `⌥⌘T` | Toggle Format Menu | All | `ShaleApp.swift:253` |
| **Palette** | `↑` / `↓` / `Return` / `Esc` | Navigate, Execute, Dismiss | All | `DocumentCommandPalette.swift:159-162` |

### 6.2 Focus Restoration & Full Keyboard Access Rules

- **Palette & Find focus handoff:** `ContentView.openPalette()` records `restoreEditorFocus`, disables raw editor input while the palette is open, and `finishPalette()` restores focus to the editor or active Find field on cancellation.
- **Full Keyboard Access:** Every interactive control uses `Button` or `Picker` (never raw `onTapGesture`). Keep `.buttonStyle(.plain)` rows (`OutlineSidebarList`, `DocumentCommandPalette`, task checkboxes) wrapped with `.contentShape(Rectangle())` and visible focus rings via default SwiftUI focus styling.

---

## 7. Mermaid Diagram Accessible Descriptions

### 7.1 Current State

`OutlinePreview` ([App/OutlinePreview.swift](../App/OutlinePreview.swift) `L170-L178`) and `InlineRichDrawer` ([App/InlineRichDrawer.swift](../App/InlineRichDrawer.swift) `L25-L29`) render Mermaid blocks with `MermaidView(body)` inside a `.accessibilityElement(children: .contain)` container carrying identifier `shale.mermaidDiagram`, but provide no spoken summary of the diagram's type or structure. Screen-reader users therefore encounter a silent or opaque canvas.

### 7.2 `MermaidAccessibilitySummarizer` Specification (`ShaleCore`)

Add a pure, zero-dependency summarizer in `ShaleCore` that inspects raw Mermaid source text once per diagram block (cached alongside `PreviewSegmenter`):

1. **Diagram Type Detection:** Inspect the first non-comment, non-blank directive (`flowchart` / `graph`, `sequenceDiagram`, `classDiagram`, `erDiagram`, `stateDiagram` / `stateDiagram-v2`, `gantt`, `pie`, `mindmap`, `gitGraph`, or fallback `"Mermaid diagram"`).
2. **Optional Title / `accTitle` & `accDescr` Support:** Honor Mermaid's standard accessibility directives if authored in the diagram:
   - `accTitle: <short title>` → overrides the generated accessibility label.
   - `accDescr: <single-line description>` or `accDescr { ... }` → overrides the generated accessibility value.
3. **Automatic Structural Summary (when `accTitle`/`accDescr` are absent):**
   - **Flowchart / Graph:** Count distinct node IDs, edge arrows (`-->`, `---`, `-.->`, `==>`), and subgraphs; extract up to the first 5 node labels → e.g. `"Flowchart diagram: 6 nodes, 7 connections. Starts with User Request, Router, Renderer."`
   - **Sequence Diagram:** Extract `participant` / `actor` declarations and message arrows (`->>`, `-->>`, `->`) → e.g. `"Sequence diagram with 3 participants (App, FileWatcher, Disk) and 5 messages."`
   - **Class / ER / State Diagrams:** Count classes/entities/states and relationships → e.g. `"State diagram with 4 states and 6 transitions."`
4. **SwiftUI View Binding:**
   ```swift
   MermaidView(body)
       .accessibilityElement(children: .ignore)
       .accessibilityLabel(summary.label)
       .accessibilityValue(summary.description)
       .accessibilityHint("Use actions to copy or read the Mermaid source.")
       .accessibilityAction(named: "Copy Mermaid Source") {
           DocumentClipboard.write(text: body)
       }
       .accessibilityAction(named: "Read Diagram Source") {
           AccessibilityNotification.Announcement(body).post()
       }
   ```
   - Never expose raw vector paths inside `MermaidView` as dozens of unlabeled accessibility elements (`.children(.ignore)` replaces noise with a single, informative element plus custom actions).

---

## 8. Verification Checklist

- [ ] Test every screen with **VoiceOver**, **Reduce Transparency**, **Reduce Motion**, **Increase Contrast**, and **Dynamic Type `AX5`**.
- [ ] Verify `OutlinePreview` headings, code blocks, tables, tasks, and Mermaid diagrams via the VoiceOver rotor.
- [ ] Verify iPhone Duo closed (`compact`), book/unfolded (`regular` `< 700 pt` and `>= 700 pt`), and iPad Split View transitions preserve selection, Find state, and collapsed sections without clipping.
- [ ] Verify macOS floating translucent windows drop to opaque surfaces under Reduce Transparency.
