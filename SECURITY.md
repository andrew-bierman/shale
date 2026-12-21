# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in Shale, please **do not** open a public issue. Instead, report it privately via GitHub Security Advisories or contact the maintainer directly.

## Security Posture

- Shale is a sandboxed `DocumentGroup` application with **no network client entitlement on macOS**, and **no embedded WebViews**. Markdown parsing and Mermaid rendering use no JavaScript. Code highlighting runs the highlight.js copy bundled with HighlightSwift in the system JavaScriptCore (`JSContext`) on device, and loads nothing over the network. On iOS, the preview pane (Preview mode, and the preview side of Split) can still fetch `https` images that a document links to, because iOS apps do not need an entitlement to make outbound connections, and Shale has no entitlement file for iOS. Shale sets no App Transport Security exception, so Apple's default applies and plain `http` image URLs are not loaded. See `docs/PRIVACY.md`.
- All Markdown parsing (`swift-markdown`, `Textual`) and diagram rendering (`MermaidKit`) run natively in Swift.
