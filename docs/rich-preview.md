# Mermaid and LaTeX in Preview

Use a fenced `mermaid` block for flowcharts, sequence, class, state and entity-relationship diagrams. Put inline LaTeX between single dollar signs on one line. For display math, use double dollar signs on a line by itself or on separate lines around the expression. Escaped dollar signs, numeric-only inline pairs, currency, and code remain literal.

Preview and Split read the document binding and render diagrams and math with bundled assets. Each wide diagram, display equation, or table scrolls horizontally within its own region. In a compact Split with limited height, the pane switcher keeps the editor and preview reachable.

Preview shows source when a renderer rejects a construct. Mermaid supports the diagram families above with local text labels. Configuration directives, clickable diagram actions, and external resources fall back to source. KaTeX uses bounded expansion and disables commands that require trust. Remote images show their alternative text. An explicit tap on an ordinary HTTP or HTTPS Markdown link opens the system handler.

The preview shell loads the vendor scripts, stylesheet, and fonts from the app bundle. Its content security policy, WebKit network rule, restricted file read directory, and navigation delegate limit resource access. Diagram SVG is rebuilt from an allowed set of elements, attributes, and local fragment references.

## Asset provenance

- Mermaid **12.4.1** uses the classic browser build `dist/mermaid.min.js` and `LICENSE` from its pinned npm tarball. The tarball SHA-512 SRI is `sha512-8uCLCSeow+N6CrNzAB54lbNFipC1DOPXZeOTeSlfvJaNUohg0A9eebmJNxs4Ik/OyEDqmF2thvyCzkwkmNnTtg==`. [Package](https://www.npmjs.com/package/mermaid/v/12.4.1) · [Security advisories](https://github.com/mermaid-js/mermaid/security/advisories)
- KaTeX **0.19.1** uses `dist/katex.min.js`, `dist/katex.min.css`, `dist/fonts/`, and `LICENSE` from its pinned npm tarball. The tarball SHA-512 SRI is `sha512-jG8uKntjSEcm2EpQOh0XturpPuuC9r3Sq5HLHdsFdWZT27E672SF19QEi+of0/YeOy15lDgRhKvr5614uRrEfA==`. [Package](https://www.npmjs.com/package/katex/v/0.19.1) · [Security advisories](https://github.com/KaTeX/KaTeX/security/advisories)

Open the [shared fixture](fixtures/rich-preview.md) on macOS, iPhone and iPad. It covers normal and malformed constructs, wide content, native tasks, and remote-resource fallback.
