# Shale Markdown — App Store Connect Listing Copy

Ready-to-paste metadata for **Shale Markdown** (`com.andrewbierman.shale`, ASC ID `6848336243`, SKU `shale-app-001`).

## App Information
- **Name:** `Shale Markdown`
- **Subtitle (≤30 chars):** `Native Markdown Viewer & Editor` *(30 chars)*
- **Primary Category:** `Productivity`
- **Secondary Category:** `Developer Tools`
- **Age Rating:** `4+` (No unrestricted web access, no user-generated content, no data collection)

## Promotional Text (≤170 chars)
> Pure native SwiftUI Markdown for macOS, iPadOS, and iOS. GitHub-style tables, syntax-highlighted code, native Mermaid diagrams, Quick Look, and live external file reload.

## Keywords (≤100 chars)
`markdown,editor,viewer,preview,gfm,mermaid,notes,plain text,developer,writing,quicklook,readme` *(92 chars)*

## Description

Shale is a fast, pure-native SwiftUI Markdown viewer and editor built for **macOS, iPadOS, and iOS**. Open, edit, and save `.md` and `.markdown` files directly from Finder, Files, or iCloud Drive — with no proprietary vaults, no Electron, and no WebView bloat.

### Native GitHub-Grade Rendering
- **Clean Typography & Tables:** Native SwiftUI rendering powered by Textual with GitHub and Default presets, full-width or focused reading columns, and native text selection.
- **Syntax-Highlighted Code Blocks:** Automatic language labels and one-click Copy buttons.
- **Pure-Native Mermaid Diagrams:** Flowcharts, sequence diagrams, class/ER/state diagrams, and more rendered directly in Swift via MermaidKit — zero JavaScript or WebViews.
- **Interactive Checklists & Alerts:** Click `- [ ]` / `- [x]` checkboxes directly in Preview and read GitHub callouts (`NOTE`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`) inline.
- **Collapsible Sections & Heading Outline:** Jump across long specs and plan documents with a toggleable Outline sidebar (`⌥⌘S`) and collapsible sections.
- **Streaming Markdown Repair:** Temporarily closes unfinished code fences, math, links, and emphasis while an AI agent or editor streams updates to disk.

### Built for Writing & Workflows
- **4 View Modes:** Preview (`⌘1`), Raw Source (`⌘2`), Split View (`⌘3`), and Inline Formatted Editor (`⌘4`) with Focus, Typewriter, and Zen modes.
- **Floating Glass Window (`macOS`):** Pin Shale above all windows (`⌥⌘F`), adjust transparency/vibrancy, or hide the title bar (`⌥⌘B`) for a distraction-free canvas.
- **External File Hot Reload:** Automatically reloads `.md` files edited by coding agents or external editors, with conflict protection if you have unsaved local edits.
- **macOS Quick Look Extension:** Press Spacebar in Finder to preview Markdown with tables, code highlighting, and Mermaid diagrams.
- **Config-Driven:** Customize every preference in Settings (`⌘,`) or `~/.config/shale/config.json` with instant reload (`⇧⌘R`).
- **Export:** Save or share clean PDF, HTML, or formatted rich text.

## What's New in 0.1.0
Initial TestFlight release of Shale Markdown for macOS, iPadOS, and iOS:
- Pure-native SwiftUI Preview with Textual + MermaidKit (zero WebViews)
- Inline Formatted Editor, Split View, Raw Source, and Focus/Typewriter/Zen modes
- macOS Floating Glass Window, Hide Title Bar mode, and Quick Look Finder extension
- Live external file hot-reload and portable `~/.config/shale/config.json`

## App Review Notes
- Shale is a local, file-based `DocumentGroup` Markdown viewer and editor. No login, account, or internet connection is required.
- To test: launch Shale, create a new document (or open any `.md` / `.markdown` file), and switch between Preview (`⌘1`), Source (`⌘2`), Split (`⌘3`), and Inline (`⌘4`) modes.
- On macOS, Finder Quick Look previews `.md` files via the embedded `ShaleQuickLook` extension (`com.andrewbierman.shale.quicklook`).

## Screenshot Shot List
1. **macOS (`2560×1600`)**:
   - *Hero Preview*: GitHub-style Preview of `Shale-Plan-Demo.md` (tables, checkboxes, syntax-highlighted code with Copy button, Mermaid diagram).
   - *Floating Glass + Inline Editor*: Floating translucent window with Catppuccin / Tokyo Night theme.
   - *Split View*: Live Markdown editing alongside native Preview.
   - *Pure Canvas (`Hide Title Bar`)*: Minimal distraction-free reading view.
   - *Finder Quick Look*: Spacebar preview of a `.md` file.
2. **iPadOS (`13-inch`) & iOS (`6.9-inch`)**:
   - Preview with Outline sidebar (iPad) / Outline sheet (iPhone), Inline Editor, and Settings.
