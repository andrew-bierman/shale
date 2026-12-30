# Shale WidgetKit, App Intents, Spotlight & Quick Look Specification

This specification defines the M5 Apple ecosystem extensions listed in [docs/ROADMAP.md](ROADMAP.md): **WidgetKit**, **App Intents & Shortcuts**, **Spotlight indexing (`CoreSpotlight`)**, and **Quick Look preview hardening**. Every component reuses existing pure Swift logic in `Sources/ShaleCore/` while preserving Shale's core invariants: pure file-based `.md` workflow, zero accounts, and **Data Not Collected** privacy.

---

## 1. Shared App Group & Sandbox Data Bridge

Widgets, Control Center controls, and App Intents execute in separate extension processes (or out-of-process Shortcut runners) that cannot access the main app's private `UserDefaults.standard` or `Application Support/Drafts` directly.

### 1.1 App Group Container

- **Entitlement:** `com.apple.security.application-groups` = `["group.com.andrewbierman.shale"]` on `Shale`, `ShaleWidgetsExtension`, and (optionally) `ShaleIntentsExtension`.
- **Shared Storage Layout** (`FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:)`):
  - `pinned-notes.json` — ordered array of pinned document descriptors (up to 8 entries): `{ id: UUID, displayName: String, folderName: String, bookmarkData: Data, cachedTitle: String, cachedExcerpt: String, cachedHeadings: [String], cachedTasks: [PinnedTaskSnapshot], updatedAt: Date }`.
  - `recent-files.json` — read-only projection of [Sources/ShaleCore/RecentFiles.swift](../Sources/ShaleCore/RecentFiles.swift) (`RecentFiles`, limit 10), synchronized whenever `RecentFilesStore` records or clears a file.
  - `quick-capture-inbox.md` (or bookmark to user-chosen inbox file) — staging file for Lock Screen Quick Capture drafts that the main app imports or appends on next foreground activation.
- **Privacy Manifest Impact:** Adding `UserDefaults(suiteName: "group.com.andrewbierman.shale")` requires appending reason **`1C8F.1`** (App Group access) to `NSPrivacyAccessedAPICategoryUserDefaults` in both `App/PrivacyInfo.xcprivacy` and the widget extension's `PrivacyInfo.xcprivacy` (see [docs/privacy-manifest-audit.md](privacy-manifest-audit.md)).
- **Security-Scoped Bookmarks:** Resolve bookmarks with `.withSecurityScope` (macOS) or standard bookmark resolution + `startAccessingSecurityScopedResource()` (iOS/iPadOS), matching [App/IOSDocumentSession.swift](../App/IOSDocumentSession.swift) (`L132-L141`). Never store plaintext full paths for display without folder disambiguation (`RecentFiles.title(for:)`).

---

## 2. WidgetKit Specification (`ShaleWidgetsExtension`)

All widgets support iOS 18+ / iPadOS 18+ / macOS 15+, adopt `.containerBackground(.fill.tertiary, for: .widget)`, apply `.widgetAccentable()` for iOS 26 tinted/clear Liquid Glass Home Screens, and never trigger network calls.

### 2.1 Pinned Markdown Note Widget (`PinnedNoteWidget`)

| Property | Specification |
| --- | --- |
| **Kind ID** | `com.andrewbierman.shale.widget.pinned-note` |
| **Configuration** | `AppIntentConfiguration` using `SelectPinnedNoteIntent` (`MarkdownFileEntity` parameter + `showTasksOnly: Bool` toggle). |
| **Supported Families** | `.systemSmall`, `.systemMedium`, `.systemLarge`, `.accessoryRectangular` (Lock Screen). |
| **Data Pipeline** | Resolves the pinned bookmark inside a `TimelineProvider` task bounded to `128 KiB` (matching `PreviewViewController.byteLimit`), extracts title with `TitleExtractor.extractTitle`, headings with `OutlineParser.parse`, stats with `DocumentStats.compute`, and task rows via `PreviewParser`. Falls back to the cached snapshot in `pinned-notes.json` if the file provider volume is temporarily unreachable. |
| **Interactive Tasks** | On `.systemMedium` and `.systemLarge`, renders up to 3 (medium) or 6 (large) interactive task rows using `Button(intent: ToggleMarkdownTaskIntent(documentID:taskIndex:))` backed by `TaskListEditor.toggleTask(in:at:)` ([Sources/ShaleCore/TaskListEditor.swift](../Sources/ShaleCore/TaskListEditor.swift)). Writes via `NSFileCoordinator` and records the write in `OwnWriteLedger` so an open Shale window reloads cleanly without raising a false conflict. |
| **Deep Link** | `.widgetURL(URL(string: "shale://open?id=\(entry.id.uuidString)"))` opens the exact document in Shale. |
| **Refresh Policy** | `.after(Date().addingTimeInterval(30 * 60))` plus explicit `WidgetCenter.shared.reloadTimelines(ofKind:)` on document save or external reload in `IOSDocumentSession` / `DocumentFileWatcher`. |

### 2.2 Recent Documents Widget (`RecentDocumentsWidget`)

| Property | Specification |
| --- | --- |
| **Kind ID** | `com.andrewbierman.shale.widget.recent-documents` |
| **Configuration** | `StaticConfiguration` reading `recent-files.json` from the App Group container. |
| **Supported Families** | `.systemMedium` (3 rows + New Document button), `.systemLarge` (6 rows + New Document + Quick Search buttons). |
| **Row Content** | Document icon (`doc.text`), disambiguated title via `RecentFiles.title(for:)`, relative modified timestamp, and optional word count badge. |
| **Interactive Links** | Each row uses `Link(destination: URL(string: "shale://recent?id=\(recent.idHash)"))`; header action uses `Button(intent: CreateQuickNoteIntent())`. |
| **Empty State** | Displays `"No Recent Markdown Files"` with a `"New Document"` button (`shale://new`). |

### 2.3 Quick Capture Lock Screen & Control Center Control (`QuickCaptureControl`)

| Property | Specification |
| --- | --- |
| **API** | `ControlWidget` (`ControlWidgetButton`, iOS 18+ / macOS 26+ Control Center, Lock Screen bottom buttons, and Action Button). |
| **Kind ID** | `com.andrewbierman.shale.control.quick-capture` |
| **Intent** | `QuickCaptureMarkdownIntent` (`openAppWhenRun = true` for immediate editor focus, or optional silent append mode when configured with a target inbox file). |
| **Visual Presentation** | SF Symbol `square.and.pencil` with concise label `"New Markdown"` and accessibility hint `"Opens a new Markdown note in Shale."`. |
| **Behavior** | Opens Shale directly into a fresh untitled document in the user's configured `defaultViewMode` (or `inline` mode if `defaultViewMode == .preview`), focusing the editor immediately so typing starts with zero extra taps. |

---

## 3. App Intents & Shortcuts (`AppIntents`)

All intents conform to `AppIntent` (Swift 6 `Sendable`), run on-device without network access, and share core logic directly from `ShaleCore`.

### 3.1 Shared Entities & Queries

- **`MarkdownFileEntity: AppEntity`**:
  - `id: String` (stable SHA-256 hash of standardized file path from `RecentFile.id`)
  - `title: String` (via `RecentFiles.title(for:)`)
  - `folder: String`
  - `lastOpened: Date`
  - `EntityStringQuery` (`MarkdownFileQuery`): searches recent and pinned documents case-insensitively by filename and folder.
- **`MarkdownHeadingEntity: AppEntity`**:
  - `id: String` (`"\(fileID)#\(heading.id)"`)
  - `title: String`, `level: Int`, `slug: String`, `lineNumber: Int`, `documentTitle: String`.
- **`MarkdownExportFormatEnum: AppEnum`**: `.html`, `.pdf`, `.richText`.

### 3.2 Intent Specifications

| Intent | Parameters | Return / Behavior | `ShaleCore` Backing |
| --- | --- | --- | --- |
| **`OpenMarkdownIntent`** | `document: MarkdownFileEntity` (or `file: IntentFile`), optional `viewMode: ShaleViewModeEnum?`, optional `headingSlug: String?` | `openAppWhenRun = true`. Launches/activates Shale, opens the security-scoped document, applies requested view mode (`preview`/`edit`/`split`/`inline`), and scrolls to `headingSlug` via `OutlineNavigation`. | `RecentFiles`, `OutlineParser`, `OutlineNavigation` |
| **`RenderMarkdownIntent`** | `source: IntentFile?` or `markdownText: String?`, `format: MarkdownExportFormatEnum` (`.html` / `.pdf`) | `openAppWhenRun = false`. Parses input into `MarkdownExportSnapshot` / `MarkdownExportDocument`, renders HTML (`MarkdownHTMLRenderer.render`) or PDF (`MarkdownPDFRenderer.render` with light-theme `MermaidRenderer.pdfData` figures, matching [App/DocumentExport.swift](../App/DocumentExport.swift) `L19-L31`), and returns `IntentFile` typed as `UTType.html` or `UTType.pdf`. | `MarkdownExportDocument`, `MarkdownHTMLRenderer`, `MarkdownPDFRenderer`, `MermaidRender` |
| **`SearchHeadingsIntent`** | `query: String`, optional `document: MarkdownFileEntity?` (defaults to all recent/pinned documents), `maxLevel: Int?` (`1...6`) | `openAppWhenRun = false`. Reads target `.md` files (capped at `512 KiB` per file), runs `OutlineParser.parse`, filters headings matching `query` (`localizedStandardContains`) and `level <= maxLevel`, and returns `[MarkdownHeadingEntity]` plus a spoken summary dialog (`"Found N matching headings"`). | `OutlineParser`, `OutlineHeading` |
| **`QuickCaptureMarkdownIntent`** | optional `initialText: String?`, optional `appendToDocument: MarkdownFileEntity?` | When `appendToDocument` is provided and `initialText` is non-empty, appends `"\n\n\(initialText)\n"` via coordinated write without opening the app; otherwise opens a new draft in Shale pre-populated via `DraftStore`. | `DraftStore`, `OwnWriteLedger` |
| **`ToggleMarkdownTaskIntent`** | `documentID: String`, `taskIndex: Int` | Used by interactive `PinnedNoteWidget` checkboxes and Shortcuts automations. Toggles the checkbox via `TaskListEditor.toggleTask(in:at:)` and refreshes widget timelines. | `TaskListEditor` |

### 3.3 `AppShortcutsProvider` (`ShaleShortcuts`)

Register concise, memorable Siri & Spotlight phrases (using `\(.applicationName)`):

- `"Open Markdown in \(.applicationName)"` → `OpenMarkdownIntent`
- `"Render Markdown to PDF in \(.applicationName)"` → `RenderMarkdownIntent` (parameterized with `.pdf`)
- `"Search headings in \(.applicationName)"` → `SearchHeadingsIntent`
- `"New Markdown note in \(.applicationName)"` → `QuickCaptureMarkdownIntent`

---

## 4. Spotlight Indexing (`CoreSpotlight` / `CSSearchableItem`)

### 4.1 Indexed Record Schema

Index opened and saved Markdown files (never temporary unsaved drafts unless the user explicitly opts in) under domain identifier `com.andrewbierman.shale.documents`:

| `CSSearchableItemAttributeSet` Property | Source in `ShaleCore` |
| --- | --- |
| `contentType` | `UTType.shaleMarkdown` (`net.daringfireball.markdown`) |
| `uniqueIdentifier` | `"shale-doc:\(sha256(standardizedPath))"` |
| `title` | `TitleExtractor.extractTitle(from:fileURL:)` |
| `displayName` | `fileURL.lastPathComponent` |
| `contentDescription` | First non-heading prose excerpt (≤ 300 chars) + top heading titles from `OutlineParser.parse` |
| `keywords` | Unique heading titles + language hints of fenced code blocks |
| `textContent` | Plain Markdown text stripped of base64/binary blobs, capped at `32 KiB` per document to keep Spotlight index lean |
| `contentModificationDate` | File modification date when already held via user-opened URL |
| Custom `CSCustomAttributeKey` (`com_andrewbierman_shale_wordCount`) | `DocumentStats.compute(text).words` |
| Custom `CSCustomAttributeKey` (`com_andrewbierman_shale_headingCount`) | `OutlineParser.parse(text).count` |

### 4.2 Lifecycle, Continuation & Privacy Hygiene

1. **Indexing Trigger:** Debounced `1.5 s` after document open or save (`IOSDocumentSession.performSave` / macOS `DocumentGroup` save), executing off the main actor via `CSSearchableIndex.default().indexSearchableItems(...)`.
2. **Result Continuation:** Handle `CSSearchableItemActionType` via `.onContinueUserActivity(CSSearchableItemActionType)` in `ShaleApp`, extracting `CSSearchableItemActivityIdentifier`, resolving the matching bookmark in `RecentFilesStore`, and opening the document cleanly.
3. **Stale & Deleted File Pruning:** Whenever `RecentFilesStore.resolve(_:)` returns `nil` (file moved or trashed), when the user taps **Clear Recents** (`IOSMoreActionsMenuContent`), or when **Reset All Settings** runs, call `CSSearchableIndex.default().deleteSearchableItems(withIdentifiers:)` / `deleteSearchableItems(withDomainIdentifiers: ["com.andrewbierman.shale.documents"])` so deleted documents never linger in Spotlight.
4. **Opt-Out Setting:** Expose a `"Index Recent Documents in Spotlight"` toggle in `ShaleSettingsView` (default `true` on iOS/iPadOS; respects macOS Spotlight natively without duplicating Finder's mdimporter entries).

---

## 5. Quick Look Preview Extension Hardening (`ShaleQuickLook`)

### 5.1 Current Implementation Audit

[QuickLookExtension/PreviewViewController.swift](../QuickLookExtension/PreviewViewController.swift) and [project.yml](../project.yml) (`L112-L146`) already establish a strong baseline:
- Bounded read: `byteLimit = 128 * 1024` (`128 KiB`) via `FileHandle(forReadingFrom: url)` (`L9`, `L55-L61`).
- Encoding-safe truncation: `cut(_:isUTF16:)` avoids splitting UTF-16 surrogate pairs or multi-byte UTF-8 code points (`L74-L90`) and prepends an italic notice when truncated or invalid UTF-8 (`L62-L70`).
- Chunked SwiftUI rendering: `OutlinePreview(..., chunksLongMarkdown: true)` prevents monolithic layout stalls on long files (`L22-L35`).
- Strict sandbox: [QuickLookExtension/ShaleQuickLook.entitlements](../QuickLookExtension/ShaleQuickLook.entitlements) grants only `app-sandbox` and `files.user-selected.read-only` (no network entitlement).
- Privacy manifest: [QuickLookExtension/PrivacyInfo.xcprivacy](../QuickLookExtension/PrivacyInfo.xcprivacy) explicitly declares zero tracking and zero data collection.

### 5.2 Hardening Roadmap

| Area | Risk Today | Hardening Action |
| --- | --- | --- |
| **Mermaid Diagram Memory & CPU Budget** | A `.md` file under `128 KiB` can still embed 20+ large Mermaid blocks; synchronous `MermaidView` layout inside `quicklookd` risks exceeding the extension memory jet-sam limit (~120 MB on macOS). | Cap rendered Mermaid diagrams in Quick Look mode (`maxQuickLookDiagrams = 6`, `maxDiagramSourceBytes = 8_192`); render any excess or oversized diagram as a syntax-highlighted `mermaid` code block with an inline caption `"Open in Shale to view full diagram."`. |
| **Cooperative Cancellation** | `preparePreviewOfFile(at:)` is `async throws`, but does not check `Task.checkCancellation()` between file I/O, `OutlineParser.parse`, and `NSHostingController` mounting when users scrub rapidly through files in Finder with arrow keys. | Insert `try Task.checkCancellation()` after disk read and after `OutlineParser.parse`; perform `Self.markdown(of:)` on a detached `.userInitiated` task before hopping to `@MainActor` for `NSHostingController` setup. |
| **Non-Regular / Symlink / FIFO Safety** | `FileHandle(forReadingFrom: url)` on a named pipe or special file masquerading as `.md` could block indefinitely. | Check `url.resourceValues(forKeys: [.isRegularFileKey])` before opening `FileHandle`; reject non-regular files cleanly with `CocoaError(.fileReadUnknown)`. |
| **Finder Icon Thumbnails (`QLThumbnailProvider`)** | Finder shows generic plain-text thumbnails until Spacebar is pressed. | Add a lightweight `ShaleQuickLookThumbnail` target (`com.apple.quicklook.thumbnail`) rendering a fast CoreGraphics preview card (document title from `TitleExtractor`, first 8 lines of prose, and a subtle Shale corner mark) under a `16 KiB` read cap and `200 ms` budget. |
| **iOS / iPadOS Files App Preview Parity** | [project.yml](../project.yml) currently embeds `ShaleQuickLook` with `destinationFilters: [macOS]` only. | Add an iOS/iPadOS `QLPreviewProvider` target (`ShaleQuickLookIOS`) sharing `OutlinePreview` and `ShaleCodeBlockStyle` so tapping `.md` files in the Files app renders full GFM tables, code blocks, alerts, and Mermaid diagrams offline. |
| **Spotlight Preview Alignment** | `QLSupportsSearchableItems` is currently `false` in `project.yml:143`. | Flip `QLSupportsSearchableItems: true` once Section 4 (`CoreSpotlight`) ships and implement `preparePreviewOfSearchableItem(identifier:queryString:)` resolving the indexed document bookmark. |
