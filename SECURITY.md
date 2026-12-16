# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in Shale, please **do not** open a public issue. Instead, report it privately via GitHub Security Advisories or contact the maintainer directly.

## Security Posture

- Shale is an offline, sandboxed `DocumentGroup` application with **no network entitlements**, **no embedded WebViews**, and **no JavaScript execution** in its Markdown or Mermaid rendering pipeline.
- All Markdown parsing (`swift-markdown`, `Textual`) and diagram rendering (`MermaidKit`) run natively in Swift.
