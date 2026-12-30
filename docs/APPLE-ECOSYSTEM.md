# Apple Ecosystem Integration (Shortcuts, URL Scheme, and Core Spotlight)

`ShaleCore` models Apple ecosystem integrations as pure, platform-neutral, `Sendable` Swift value types so macOS and iOS targets share identical parsing, validation, and indexing behavior without duplicating business logic inside App Intents or Core Spotlight adapters.

## 1. Shortcuts Core (`ShaleShortcutsCore.swift`)

`ShaleShortcutAction` defines the canonical set of automation actions exposed to App Intents / Shortcuts:

| Action | Identifier | Read-Only | Deep Link |
| :--- | :--- | :---: | :--- |
| `openDocument(_:)` | `com.andrewbierman.shale.shortcut.open-document` | Yes | `shale://open` |
| `createDocument(title:content:folderPath:)` | `com.andrewbierman.shale.shortcut.create-document` | No | `shale://new` |
| `searchDocuments(query:limit:)` | `com.andrewbierman.shale.shortcut.search-documents` | Yes | `shale://search` |
| `listOutline(path:)` | `com.andrewbierman.shale.shortcut.list-outline` | Yes | `shale://outline` |
| `exportDocument(path:format:)` | `com.andrewbierman.shale.shortcut.export-document` | Yes | `shale://export` |
| `listRecentDocuments(limit:)` | `com.andrewbierman.shale.shortcut.list-recent-documents` | Yes | `shale://recent` |
| `openSettings` | `com.andrewbierman.shale.shortcut.open-settings` | Yes | `shale://settings` |

Every action, document reference (`ShaleDocumentReference`), and structured result (`ShaleShortcutResult` / `ShaleShortcutPayload`) conforms to `Codable`, `Hashable`, and `Sendable`.

## 2. `shale://` Deep-Link Router (`ShaleURLRouter`)

`ShaleURLRouter.parse(_:)` and `ShaleURLRouter.url(for:)` provide a lossless, security-hardened bidirectional URL contract:

| Route | Parameters | Example |
| :--- | :--- | :--- |
| `open` | `path` (required), `heading` (optional slug), `line` (optional `>= 1`) | `shale://open?path=/Users/you/Notes/plan.md&heading=roadmap&line=18` |
| `new` | `title` (optional), `body` (optional), `folder` (optional) | `shale://new?title=Scratch&folder=/Users/you/Notes` |
| `search` | `q` or `query` (required), `limit` (optional `1...100`) | `shale://search?q=mermaid&limit=20` |
| `outline` | `path` (required) | `shale://outline?path=/Users/you/Notes/spec.md` |
| `export` | `path` (required), `format` (`html`, `pdf`, `rtf`, `markdown`) | `shale://export?path=/Users/you/Notes/spec.md&format=pdf` |
| `recent` | `limit` (optional `1...100`) | `shale://recent?limit=10` |
| `settings` | none | `shale://settings` |

### Validation & Security Invariants

- **Scheme & route enforcement**: Only `shale://` (case-insensitive) with a known host and empty/root path is accepted.
- **Path traversal rejection**: Any `..` path segment or Windows-style `\` separator fails with `.unsafePath`.
- **Control character rejection**: C0/DEL control scalars are rejected across paths, titles, headings, and queries (newlines and tabs are permitted inside `new`'s `body` payload only).
- **Bounded inputs**: Queries are capped at 512 characters, bodies at 65,536 characters, and result limits at `1...100`.

## 3. Core Spotlight Indexing (`SpotlightDocumentIndex.swift`)

`SpotlightDocumentIndexBuilder.build(...)` turns raw Markdown text into a `SpotlightDocumentRecord` ready for `CSSearchableItemAttributeSet`:

- **Title & outline**: Reuses `TitleExtractor` and `OutlineParser` so Spotlight titles and heading anchors match the editor and Quick Look preview.
- **Inline `#tag` extraction**: Extracts deduplicated lowercase tags (including nested tags like `#work/q4`) while skipping YAML front matter, fenced code blocks, inline code spans, HTML comments, ATX headings, and URL fragments.
- **Plain-text snippet**: Strips Markdown decoration, links, list prefixes, and code blocks, collapsing whitespace and truncating cleanly at a word boundary (default 240 characters).
- **Deterministic incremental indexing**: Computes a 64-bit FNV-1a hex `contentHash` over exact UTF-8 source bytes. `SpotlightIndexDiff.compute(previous:current:)` returns the minimal `upsert` batch and sorted `deleteIDs` so background Spotlight refreshes skip unchanged documents.
