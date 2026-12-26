# Architecture Overview

Shale renders **Markdown**, syntax-highlighted code, tables, and diagrams natively on Apple platforms with zero Electron overhead.

## Key Capabilities

- [x] Instant preview, inline editing, and live split view
- [x] Eleven built-in themes including *Tokyo Night* and *Catppuccin*
- [x] Native outline sidebar for long technical specs
- [ ] Export formatted HTML or plain text in one click

> Good tools stay out of the way until you need them.

## Sample Configuration

```swift
struct ShaleConfig: Codable {
    var defaultViewMode: String = "Preview"
    var theme: String = "Tokyo Night"
    var showOutlineByDefault: Bool = true
    var showWordCountFooter: Bool = true
}
```

## Platform Support

| Platform | Engine | Status |
| --- | --- | --- |
| iPhone | SwiftUI + Textual | Ready |
| iPad | Split Navigation | Ready |
| macOS | AppKit + Quick Look | Ready |
