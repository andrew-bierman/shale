# Native Rich Preview Architecture

Shale renders Markdown **100% natively in Swift and SwiftUI** — with zero `WKWebView`. Markdown parsing and Mermaid rendering use no JavaScript. Code highlighting runs the highlight.js copy bundled with HighlightSwift in the system JavaScriptCore (`JSContext`) on device, and loads nothing over the network. The preview pane (Preview mode, and the preview side of Split) fetches an image only when the document links to one with an `https` URL, using Textual's default image loader. Shale sets no App Transport Security exception, so plain `http` image URLs are not loaded. Parsing, code highlighting, math, and Mermaid diagrams stay on device. See [Privacy](PRIVACY.md).

## Pipeline

1. **Streaming Markdown Repair (`MarkdownStreamRepair` in `ShaleCore`)**
   - Render-time preprocessor (enabled by `repairStreamingMarkdown`, never mutates `document.text`) that temporarily closes unclosed fenced code blocks, display math (`$$`), inline code spans, inline links, and emphasis delimiters (`***`, `**`, `~~`, `*`, `_`) when an AI agent or Split View user is mid-write.
2. **Document Segmentation (`PreviewSegmenter` in `ShaleCore`)**
   - Splits the document into heading-anchored `PreviewSection`s and separates:
     - `.markdown(String)` → rendered via `Textual.StructuredText` (`gitHub` or `default` style, `[.math]` extension via `SwiftUIMath`, and custom `ShaleGitHubCodeBlockStyle` with language headers and one-click Copy).
     - `.taskList([PreviewTaskRow])` → rendered as native interactive SwiftUI checkboxes with `Textual.InlineText` and `TaskListEditor` toggling.
     - `.alert(GitHubAlert)` → rendered as native GitHub-style callout cards (`NOTE`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`).
     - `.mermaid(body, source)` → rendered synchronously in pure Swift via `MermaidKit` (`MermaidView`).
   - YAML front matter at the top of a file is emitted as a fenced `yaml` code block, and the outline skips it, so a YAML `# comment` is not a heading. `MarkdownFrontMatter` decides for both and is strict: line 1 is `---`, the first line with content is a top-level `key:` (without spaces, or quoted), every other line is blank, a key, a `- ` item, an indented continuation, or a comment, and a `---` or `...` line closes the block. Otherwise the document is plain Markdown, and an opening `---` stays a thematic break.
3. **Quick Look Extension (`ShaleQuickLook`)**
   - Shares the exact same `OutlinePreview` + `ShaleCodeBlockStyle` + `Textual` + `MermaidRender` pipeline for Finder Spacebar previews on macOS.
