# Shale Markdown — App Store Connect Listing Copy

Live metadata for **Shale Markdown** (`com.andrewbierman.shale`, ASC ID `6848336243`, SKU `shale-app-001`).

## App Information
- **Name:** `Shale Markdown`
- **Subtitle (≤30 chars):** `Fast Native Markdown Editor` *(27 chars)*
- **Primary Category:** `Productivity`
- **Secondary Category:** `Developer Tools`
- **Age Rating:** `4+` (`FOUR_PLUS`)
- **Copyright:** `© 2026 Bierman Collective LLC`
- **Pricing:** Free (`$0.00`), All 175 Territories
- **Privacy Policy URL:** `https://biermancollective.com/privacy-policy`
- **Support URL:** `https://github.com/andrew-bierman/shale/issues`
- **Marketing URL:** `https://biermancollective.com`

## Promotional Text (≤170 chars)
> Pure native SwiftUI Markdown for macOS, iPadOS, and iOS. GitHub-style tables, syntax-highlighted code, native Mermaid diagrams, Quick Look, and live external file reload.

## Keywords (≤100 chars)
`markdown,editor,viewer,preview,gfm,mermaid,notes,plain text,developer,writing,quicklook,readme` *(92 chars)*

## Description

Shale is a fast, pure-native SwiftUI Markdown viewer and editor built for macOS, iPadOS, and iOS. Open, edit, and save `.md` and `.markdown` files directly from Finder, Files, or iCloud Drive — with no proprietary vaults, no Electron, and no WebView bloat.

Native GitHub-Grade Rendering:
- Clean Typography & Tables: Native SwiftUI rendering powered by Textual with GitHub and Default presets, full-width or focused reading columns, and native text selection.
- Syntax-Highlighted Code Blocks: Automatic language labels and one-click Copy buttons.
- Pure-Native Mermaid Diagrams: Flowcharts, sequence diagrams, class/ER/state diagrams, and more rendered directly in Swift via MermaidKit — zero JavaScript or WebViews.
- Interactive Checklists & Alerts: Click task list checkboxes directly in Preview and read GitHub callouts (NOTE, TIP, IMPORTANT, WARNING, CAUTION) inline.
- Collapsible Sections & Heading Outline: Jump across long specs and plan documents with a toggleable Outline sidebar and collapsible sections.
- Streaming Markdown Repair: Temporarily closes unfinished code fences, math, links, and emphasis while an AI agent or external editor updates a file on disk.

Built for Writing & Workflows:
- 4 View Modes: Preview, Raw Source, Split View, and Inline Formatted Editor with Focus, Typewriter, and Zen modes.
- Floating Glass Window (macOS): Pin Shale above all windows, adjust transparency/vibrancy and title bar style, or hide the title bar for a distraction-free canvas.
- External File Hot Reload: Automatically reloads `.md` files edited by coding agents or external editors, with conflict protection if you have unsaved local edits.
- macOS Quick Look Extension: Press Spacebar in Finder to preview Markdown with tables, code highlighting, and Mermaid diagrams.
- Config-Driven: Customize preferences in Settings or `~/.config/shale/config.json` with instant reload.
- Export: Save or share clean PDF, HTML, or formatted rich text.

## App Review Notes
- Shale is a local, file-based `DocumentGroup` Markdown viewer and editor. No login or account is required. Reading and editing local files does not need a network connection. If a document links an `https` image, the preview pane on iPhone and iPad (Preview mode, and the preview side of Split) downloads that image. Shale sets no App Transport Security exception, so plain `http` image URLs are not loaded. Parsing, code highlighting, math, and diagrams stay on device.
- To test: launch Shale, create a new document (or open any `.md` / `.markdown` file), and switch between Preview (`Cmd+1`), Edit (`Cmd+2`), Split (`Cmd+3`), and Inline (`Cmd+4`). The mode is Edit, not Source.
- On macOS, Finder Quick Look previews `.md` files via the embedded `ShaleQuickLook` extension (`com.andrewbierman.shale.quicklook`).

## Screenshots
- **macOS (`APP_DESKTOP`, `2560×1600`)**: `docs/screenshots/macos/01-preview.png` .. `04-pure-canvas.png`
- **iPhone (`APP_IPHONE_67`, `1320×2868`)**: `docs/screenshots/ios/01-preview.png` .. `03-edit.png`
- **iPad (`APP_IPAD_PRO_3GEN_129`, `2048×2732`)**: `docs/screenshots/ipad/01-preview.png` .. `03-split.png`
