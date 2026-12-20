# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in Shale, please **do not** open a public issue. Instead, report it privately via GitHub Security Advisories or contact the maintainer directly.

## Security Posture

- Shale is a sandboxed `DocumentGroup` application with **no network client entitlement on macOS**, **no embedded WebViews**, and **no JavaScript execution** in its Markdown or Mermaid rendering pipeline. iOS Preview can still fetch `http` and `https` images that a document links to, because iOS does not use the macOS entitlement file. See `docs/PRIVACY.md`.
- All Markdown parsing (`swift-markdown`, `Textual`) and diagram rendering (`MermaidKit`) run natively in Swift.
