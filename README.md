# Shale

A fast, **100% pure-native SwiftUI** Markdown viewer and editor for **macOS, iPadOS, and iOS** — file-based, zero WebViews, zero Electron, and MIT-licensed.

![Shale for macOS](docs/screenshots/hero-macos.png)

## Features

- **Files First:** Open, edit, and save `.md` and `.markdown` files directly from Finder, Files, or iCloud Drive — no vaults or proprietary databases.
- **GitHub-Grade Native Preview:** Powered by [Textual](https://github.com/gonzalezreal/textual) (`StructuredText` + `SwiftUIMath`) with GFM tables, language-labeled code blocks with one-click **Copy**, native interactive `- [ ]` / `- [x]` checklists, inline GitHub alerts (`NOTE`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`), and collapsible heading sections.
- **Pure-Native Mermaid Diagrams:** Flowcharts, sequence, class, ER, and state diagrams rendered natively in CoreGraphics via [MermaidKit](https://github.com/2389-research/MermaidKit) — zero JavaScript or `WKWebView`.
- **Streaming Markdown Repair:** Temporarily closes unfinished code fences, math, links, and emphasis while an agent writes to disk or while typing in Split View.
- **4 View Modes + Writing Modes:** Preview (`⌘1`), Source (`⌘2`), Split View (`⌘3`), and Inline Formatted Editor (`⌘4`), with Normal, Focus, Typewriter, and Zen modes plus heading/code-fence folding (`⌥⌘[`, `⌥⌘]`).
- **Floating Glass Window & Pure Canvas (`macOS`):** Pin above all windows (`⌥⌘F`), adjust transparency/glass material, or hide the title bar (`⌥⌘B`).
- **macOS Quick Look Extension:** Press Spacebar in Finder to preview Markdown with tables, syntax highlighting, and Mermaid diagrams.
- **External File Hot Reload:** Automatically reloads disk changes with conflict protection if you have unsaved local edits.
- **Config-Driven:** Configure everything in Settings (`⌘,`) or `~/.config/shale/config.json` (reload anytime with `⇧⌘R`).

## Keyboard Shortcuts (macOS)

| Shortcut | Action |
| :--- | :--- |
| `⌘1` / `⌘2` / `⌘3` / `⌘4` | Preview / Source / Split / Inline Editor |
| `⌥⌘S` | Toggle Outline Sidebar |
| `⌥⌘F` | Float Above Windows (Pin) |
| `⌥⌘R` | Snap Floating Window to Top-Right |
| `⌥⌘B` | Toggle Title Bar (Pure Canvas) |
| `⌥⌘[` / `⌥⌘]` | Fold / Unfold Section or Code Block |
| `⇧⌘P` | Command Palette |
| `⇧⌘R` | Reload `~/.config/shale/config.json` |
| `⌘,` | Settings |

## Configuration (`~/.config/shale/config.json`)

Shale syncs Settings bidirectionally with `~/.config/shale/config.json` (on macOS). Partial JSON files are supported — any omitted key falls back to its default:

```json
{
  "defaultViewMode": "Split",
  "toolbarModeStyle": "Minimal Toggle",
  "theme": "System",
  "previewStyle": "GitHub",
  "readingWidth": "Full Width",
  "windowTransparency": 0.0,
  "hideTitleBar": false,
  "repairStreamingMarkdown": true
}
```

## Architecture

- `Sources/ShaleCore/` — Pure Swift 6 library (`MarkdownDocument`, `PreviewSegmenter`, `MarkdownStreamRepair`, `EditorFolding`, `OutlineParser`, `TaskListEditor`, `AlertParser`, `ShaleConfig`, exporters).
- `Tests/ShaleCoreTests/` — Swift Testing unit test suite.
- `App/` — Universal macOS / iPadOS / iOS SwiftUI `DocumentGroup` app.
- `QuickLookExtension/` — Pure-native macOS `QLPreviewingController` extension (`ShaleQuickLook`).
- `project.yml` — XcodeGen specification generating `Shale.xcodeproj`.

## Build & Test

```sh
./Scripts/check-version.sh
nice -n 10 swift test
xcodegen generate
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'platform=macOS' -jobs 3 CODE_SIGNING_ALLOWED=NO build
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'generic/platform=iOS Simulator' -jobs 3 CODE_SIGNING_ALLOWED=NO build
```

## License

MIT — see [LICENSE](LICENSE).
