# Shale

A fast, native Markdown viewer and editor for Mac, iPad, and iPhone. Open any `.md` file directly from Finder, Files, or iCloud Drive and start reading or writing immediately—with GitHub-style tables, syntax-highlighted code, native diagrams, and live file reload. No vaults, no accounts, and free under MIT.

![Shale for macOS](docs/screenshots/hero-macos.png)

## Get Shale

App Store and TestFlight links coming soon. To build from source, see [CONTRIBUTING.md](CONTRIBUTING.md).

## What it does

- Opens on a welcome screen with New Document, Open and your recent files, unless there is a document to return to. Settings > General > When Shale Opens can start a new blank note instead.
- Opens and saves plain `.md` / `.markdown` files in place. On iPhone and iPad, edits autosave to the file you opened (`⌘S` saves at once on a hardware keyboard).
- Streaming repair: while an agent is still writing a file, unfinished code fences, math, and links render cleanly instead of breaking the page.
- Mermaid flowcharts, sequence, class, ER, and state diagrams, drawn natively via [MermaidKit](https://github.com/2389-research/MermaidKit).
- GitHub-style preview via [Textual](https://github.com/gonzalezreal/textual): tables, code blocks with a Copy button, clickable checklists, `NOTE`/`TIP`/`WARNING` alerts, collapsible headings.
- On iPhone and iPad: unsaved text is kept until you save or discard it, a window reopens its file, and More > Open Recent lists your last ten.
- Print (`⌘P`) and export to PDF or HTML: tables with repeating headers, shaded code, working links, titled alerts and drawn Mermaid diagrams, on A4 or US Letter by region.
- Opens documents formatted and editable in the Inline view. Preview, Edit (raw Markdown) and Split are one click away, plus Focus, Typewriter, and Zen writing modes.
- On macOS: pin the window above everything, adjust transparency, hide the title bar, and preview Markdown in Finder with Quick Look.

## Keyboard Shortcuts (macOS)

| Shortcut | Action |
| :--- | :--- |
| `⌘1` / `⌘2` / `⌘3` / `⌘4` | Preview / Edit / Split / Inline Editor |
| `⌥⌘S` | Toggle Outline Sidebar |
| `⌥⌘F` | Float Above Windows (Pin) |
| `⌥⌘R` | Snap Floating Window to Top-Right |
| `⌥⌘B` | Toggle Title Bar (Pure Canvas) |
| `⌥⌘[` / `⌥⌘]` | Fold / Unfold Section or Code Block |
| `⌘F` | Find & Replace |
| `⌘G` / `⇧⌘G` | Next / Previous Match |
| `⌘P` | Print |
| `⇧⌘P` | Command Palette |
| `⇧⌘R` | Reload `~/.config/shale/config.json` |
| `⌘,` | Settings |

On iPad with a hardware keyboard, `⌘O` opens a file, `⌥⌘S` shows or hides the outline, and the view mode, find and formatting shortcuts match macOS.

## Configuration (`~/.config/shale/config.json`)

Shale syncs Settings bidirectionally with `~/.config/shale/config.json` (on macOS). Partial JSON files are supported — any omitted key falls back to its default:

```json
{
  "launchBehavior": "Welcome Window",
  "defaultViewMode": "Inline",
  "toolbarModeStyle": "Compact Icons",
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

## License

MIT — see [LICENSE](LICENSE).
