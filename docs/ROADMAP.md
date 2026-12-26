# Shale Roadmap

Shale targets OpenMark-class Markdown viewing and editing parity across **macOS**, **iPadOS**, and **iOS** while staying 100% file-based, fast, and free/MIT.

## Core Principles

1. **Pure file-based workflow**: Direct `.md` / `.markdown` editing via `DocumentGroup` (no vaults, no proprietary databases).
2. **Universal Apple UI**: Native SwiftUI on macOS 15+, iPadOS 18+ (Split View, Stage Manager multi-window, `NavigationSplitView`, hardware keyboard shortcuts), and iOS 18+.
3. **Zero-warning Swift 6**: Modular `ShaleCore` package with thorough unit tests.

## Milestones

### M1 — Foundation (Scaffold)
- `MarkdownDocument` (`FileDocument` for `.md` / `.markdown`)
- In-place saving on every platform: `DocumentGroup` on macOS; coordinated `UIDocument` autosave, `⌘S`, and Save for untitled documents on iOS / iPadOS
- Kept drafts for untitled text, recent files, and window restore on iOS / iPadOS
- `OutlineParser` (heading hierarchy `#`..`######` with slugs & line numbers)
- `TaskListEditor` (non-destructive `- [ ]` / `- [x]` checkbox toggling)
- `AlertParser` (GitHub-style `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`)
- `TitleExtractor` (auto-title from first H1 or filename)
- Universal `DocumentGroup` app with Preview / Edit / Split toggle and adaptive TOC sidebar

### M2 — Rich GFM Preview & Code
- Full GFM preview renderer (headings, lists, tables, blockquotes, links, images, GitHub alerts) + interactive task-checkbox writeback in Preview mode
- Syntax-highlighted code blocks (20+ languages) + copy-code button
- Resizable Table of Contents outline sidebar with jump-to-heading navigation

### M3 — Productive Editing & Navigation
- Find & Replace (`⌘F`) and Command Palette (`⌘⇧P`) across macOS & iPadOS hardware keyboards
- Smart writing tools: list renumbering, table Tab navigation/alignment, bracket/quote auto-pairing, `[[wiki-links]]` within the same folder
- Writing modes (Focus, Typewriter, Zen) + 4 themes (Default, Nord, Solarized, One Dark) + Dark Mode

### M4 — Diagrams, Math & Export
- Mermaid diagrams + LaTeX math rendering in Preview
- Export to PDF, HTML, and copy as Rich Text / Markdown

### M5 — Apple Ecosystem Integration
- Quick Look extension for `.md` in Finder / Files
- Spotlight indexing, App Intents / Shortcuts, Apple Writing Tools support
- iPadOS Stage Manager / Split View multi-window polish
