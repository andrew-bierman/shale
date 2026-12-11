# Vellum

Free, native SwiftUI Markdown viewer and editor for **macOS, iPadOS, and iOS** — file-based, fast, and MIT-licensed, with zero vaults or database bloat.

## Philosophy

- **Files first**: Open, edit, and save `.md` and `.markdown` files directly from Finder, Files, or iCloud Drive. No proprietary vaults, no background indexing databases, no lock-in.
- **Native across Apple platforms**: Universal SwiftUI `DocumentGroup` app targeting macOS 15+, iPadOS 18+, and iOS 18+ (including iPadOS Split View, Stage Manager multi-window, and hardware keyboard shortcuts).
- **OpenMark-class polish**: Fast live preview, GitHub Flavored Markdown, interactive task lists, GitHub alerts, TOC outline sidebar, syntax-highlighted code blocks, Mermaid & LaTeX, and Apple ecosystem integration.
- **Free & open**: MIT-licensed.

## Architecture

- `Sources/VellumCore/` — Pure Swift 6 library (`MarkdownDocument`, `OutlineParser`, `TaskListEditor`, `AlertParser`, `TitleExtractor`, and future parsers/renderers).
- `Tests/VellumCoreTests/` — Swift Testing unit tests for `VellumCore`.
- `App/` — Universal macOS / iPadOS / iOS SwiftUI `DocumentGroup` application (`VellumApp.swift`, `ContentView.swift`).
- `project.yml` — XcodeGen specification generating `Vellum.xcodeproj`.

## Quick Start

```sh
# Run core unit tests
nice -n 10 swift test

# Generate Xcode project and build for macOS
xcodegen generate
nice -n 10 xcodebuild -project Vellum.xcodeproj -scheme Vellum -destination 'platform=macOS' -jobs 3 CODE_SIGNING_ALLOWED=NO build

# Build for iOS / iPadOS Simulator
nice -n 10 xcodebuild -project Vellum.xcodeproj -scheme Vellum -destination 'generic/platform=iOS Simulator' -jobs 3 CODE_SIGNING_ALLOWED=NO build
```
