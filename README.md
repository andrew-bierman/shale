<p align="center">
  <img src="assets/shale-mark.png" width="96" alt="Shale">
</p>

<h1 align="center">Shale</h1>

<p align="center">
  A fast, <strong>100% pure-native SwiftUI</strong> Markdown viewer and editor for <strong>macOS, iPadOS, and iOS</strong> — file-based, zero WebViews, zero Electron, and MIT-licensed.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License">
  <img src="https://img.shields.io/badge/Swift-6.0-orange.svg" alt="Swift 6">
  <img src="https://img.shields.io/badge/Platforms-macOS%2015%2B%20%7C%20iOS%2018%2B%20%7C%20iPadOS%2018%2B-lightgrey.svg" alt="Platforms">
</p>

![Shale for macOS](docs/screenshots/hero-macos.png)

## iOS & iPadOS

<p align="center">
  <img src="docs/screenshots/ios/01-preview.png" width="24%" alt="Shale iPhone Preview">
  <img src="docs/screenshots/ipad/01-preview.png" width="36%" alt="Shale iPad Preview">
  <img src="docs/screenshots/ipad/03-split.png" width="36%" alt="Shale iPad Split View">
</p>

## Features

- **Files First:** Open, edit, and save `.md` and `.markdown` files directly from Finder, Files, or iCloud Drive — no vaults or proprietary databases.
- **GitHub-Grade Native Preview:** Powered by [Textual](https://github.com/gonzalezreal/textual) (`StructuredText` + `SwiftUIMath`) with GFM tables, language-labeled code blocks with one-click **Copy**, native interactive `- [ ]` / `- [x]` checklists, inline GitHub alerts (`NOTE`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`), and collapsible heading sections.
- **Pure-Native Mermaid Diagrams:** Flowcharts, sequence, class, ER, and state diagrams rendered natively in CoreGraphics via [MermaidKit](https://github.com/2389-research/MermaidKit) — zero JavaScript or `WKWebView`.
- **Streaming Markdown Repair:** Temporarily closes unfinished code fences, math, links, and emphasis while an agent writes to disk or while typing in Split View.
- **4 View Modes + Writing Modes:** Preview (`⌘1`), Source (`⌘2`), Split View (`⌘3`), and Inline Formatted Editor (`⌘4`), with Normal, Focus, Typewriter, and Zen modes plus heading/code-fence folding (`⌥⌘[`, `⌥⌘]`).
- **Floating Glass Window & Title Bar Styles (`macOS`):** Pin above all windows (`⌥⌘F`), adjust transparency/vibrancy, pick a **Title Bar Style** (`Soft Blur`, `Frosted Blur`, `Solid`, `Transparent`), show/hide the toolbar Pin button, or hide the title bar (`⌥⌘B`) for a pure canvas.
- **macOS Quick Look Extension:** Press Spacebar in Finder to preview Markdown with tables, syntax highlighting, and Mermaid diagrams.
- **External File Hot Reload:** Automatically reloads disk changes with conflict protection if you have unsaved local edits.
- **Config-Driven:** Configure everything in Settings (`⌘,`) — including one-click **Reset All Settings to Defaults** — or `~/.config/shale/config.json` (reload anytime with `⇧⌘R`).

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
  "showPinButtonInToolbar": true,
  "theme": "System",
  "previewStyle": "GitHub",
  "readingWidth": "Full Width",
  "titleBarStyle": "Soft Blur",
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
- `Scripts/generate-icons.swift` — Pure-Swift gradient icon generator producing transparent macOS squircle icons and opaque iOS icons from `assets/shale-mark.png`.
- `project.yml` — XcodeGen specification generating `Shale.xcodeproj`.

## Build & Test

```sh
./Scripts/check-version.sh
nice -n 10 swift test
xcodegen generate
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'platform=macOS' ARCHS=arm64 ONLY_ACTIVE_ARCH=NO -jobs 3 CODE_SIGNING_ALLOWED=NO build
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'generic/platform=iOS Simulator' -jobs 3 CODE_SIGNING_ALLOWED=NO build
```

## License

MIT — see [LICENSE](LICENSE).
