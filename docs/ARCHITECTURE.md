# Shale Architecture

Shale is a native macOS and iOS Markdown viewer and editor organized around a pure-Swift, strictly concurrent (`Swift 6.0`, `SWIFT_STRICT_CONCURRENCY = complete`) core package (`ShaleCore`) shared by the multiplatform SwiftUI app (`App/`) and the macOS Finder Quick Look extension (`QuickLookExtension/`).

## Module Layout

| Target / Folder | Platform | Responsibility |
| :--- | :--- | :--- |
| `Sources/ShaleCore` | macOS 15+, iOS 18+ | Platform-neutral Markdown parsing, streaming repair, chunking, editing, export (HTML/RTF/PDF), config schema & sync policy, storage, file sync, and Liquid Glass tokens. |
| `App/` | macOS 15+, iOS 18+ | SwiftUI document shell (`ShaleApp`, `ContentView`), native text & inline editors, preview host (`OutlinePreview`), command palette, settings, floating macOS window bridge, and iOS session manager. |
| `QuickLookExtension/` | macOS 15+ | Sandboxed `QLPreviewingController` hosting `OutlinePreview` with bounded 128 KiB reads, adaptive Light/Dark appearance, and truncation-safe streaming repair. |
| `Tests/ShaleCoreTests` | macOS / SwiftPM | Fast Swift Testing unit, hardening, security, and performance suites run on every PR (`swift test`). |
| `Tests/QuickLookTests` | macOS | End-to-end AppKit / `QLPreviewingController` tests covering real files, accessibility trees, and UTF-8/UTF-16 truncation boundaries. |
| `UITests/` | macOS, iOS | XCUITest suites verifying multi-window workflows, accessibility, keyboard shortcuts, and external reload flows. |

## Core Subsystems

### 1. Document Lifecycle & External File Sync
- **`MarkdownDocument` & `MarkdownText`**: Strict UTF-8 decoding preserves exact bytes (including UTF-8 BOM and CRLF/LF line endings) when opening and saving editable documents; lossy display decoding (`decodeForDisplayWithValidity`) is isolated to read-only Quick Look previews.
- **`DocumentFileWatcher` + `ChangeDebounce` + `ExternalFileSyncPolicy` + `OwnWriteLedger`**:
  - Watches both the open file descriptor and its parent directory (handling atomic renames).
  - Coalesces burst writes with a quiet window bounded by `maximumWait` so streaming agents trigger periodic refreshes without starving the UI.
  - `OwnWriteLedger` tracks bounded SHA-256 digests of Shale's own saves so typing while a save flushes never triggers a false conflict.
  - `ExternalFileSyncPolicy` enforces byte-exact clean/dirty checks and safe reload/conflict decisions.

### 2. Parsing, Streaming Repair & Chunked Preview
- **`OutlineParser` & `TitleExtractor`**: Line-based CommonMark ATX/Setext heading and YAML frontmatter parsers that skip fenced code blocks and HTML comments, producing GitHub-compatible anchor slugs.
- **`MarkdownStreamRepair`**: Idempotent repair pass that temporarily closes unclosed code fences, math blocks, links, and inline delimiters while an external tool streams into an open file.
- **`PreviewSegmenter` & `MarkdownChunker`**: Splits documents by outline sections and bounds large sections into fence-, math-, and table-safe chunks so Finder Quick Look and live previews stay responsive on multi-thousand-line files.

### 3. Bidirectional Configuration (`~/.config/shale/config.json`)
- **`ShaleConfig`** models all portable settings with lenient per-key JSON decoding (unknown keys ignored; invalid/null/wrong-type values fall back individually) and explicit `validate()` / `sanitized()` bounds.
- **`docs/config.schema.json`** is enforced in CI by `Scripts/validate-config-schema.py` and `EditingAuditFixTests` so Swift defaults, enums, numeric bounds, and JSON Schema never drift.
- **`ShaleConfigStore` + `ShaleConfigSyncPolicy`**: Never overwrites an unreadable or malformed user config file; holds cleanly with a user-visible status notice until fixed or explicitly reset.

### 4. Export Pipeline
- **`MarkdownExportSnapshot` -> `MarkdownExportDocument`**: Captures immutable text and sanitized filesystem-safe basenames (<= 250 decomposed UTF-8 bytes) and lowers `swift-markdown` AST into sendable blocks/inlines with GitHub Alerts and pipe tables.
- **`MarkdownHTMLRenderer` / `MarkdownRichTextRenderer` / `MarkdownPDFRenderer`**: Share strict link allowlisting (`http`, `https`, `mailto`, `#anchor`), escape all raw HTML, support Mermaid diagram rendering, and produce deterministic standalone HTML, RTF, and selectable Core Text PDFs.

### 5. Liquid Glass & Accessibility Degradation
- **`ShaleGlassSurfaceModifier` & `ShaleGlassContainer`** (`Sources/ShaleCore/ShaleGlassSurface.swift`) adopt native `.glassEffect` / `GlassEffectContainer` on macOS 26 / iOS 26+ when Reduce Transparency is off, falling back to `.regularMaterial` on macOS 15 / iOS 18 and high-contrast opaque bordered surfaces whenever `accessibilityReduceTransparency` is active.
- **`FloatingWindowModifier` & `ShaleSettings`** observe both SwiftUI (`accessibilityReduceTransparency`, `accessibilityReduceMotion`) and AppKit (`NSWorkspace.shared`) accessibility flags to disable window translucency and frame snap animations automatically.
