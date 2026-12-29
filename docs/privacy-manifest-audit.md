# Shale Privacy Manifest & Required-Reason API Audit

**Scope:** `App/`, `Sources/ShaleCore/`, `QuickLookExtension/`, and Swift Package dependencies pinned in [Package.resolved](../Package.resolved).
**Targets:**
- `Shale` (`com.andrewbierman.shale`) — universal macOS 15+ / iOS 18+ application; manifest at [App/PrivacyInfo.xcprivacy](../App/PrivacyInfo.xcprivacy).
- `ShaleQuickLook` (`com.andrewbierman.shale.quicklook`) — macOS Quick Look preview extension; manifest at [QuickLookExtension/PrivacyInfo.xcprivacy](../QuickLookExtension/PrivacyInfo.xcprivacy).

---

## 1. Executive Summary

| Check | `Shale` (`App/`) | `ShaleQuickLook` (`QuickLookExtension/`) | Status |
| --- | --- | --- | --- |
| `NSPrivacyTracking` | `false` | `false` | Pass |
| `NSPrivacyTrackingDomains` | `[]` | `[]` | Pass |
| `NSPrivacyCollectedDataTypes` | `[]` (Data Not Collected) | `[]` (Data Not Collected) | Pass |
| `NSPrivacyAccessedAPICategoryUserDefaults` | Declared (`CA92.1`) | Not used | Pass |
| `NSPrivacyAccessedAPICategoryFileTimestamp` | Declared (`C617.1`) | Not used directly (see Section 3) | Pass |
| `NSPrivacyAccessedAPICategorySystemBootTime` | Not required (`ContinuousClock` only; see Section 2.3) | Not used | Pass |
| `NSPrivacyAccessedAPICategoryDiskSpace` | Not used | Not used | Pass |
| `NSPrivacyAccessedAPICategoryActiveKeyboards` | Not used | Not used | Pass |
| `ITSAppUsesNonExemptEncryption` | `false` ([App/Info.plist](../App/Info.plist)) | Inherited / no custom encryption | Pass |

---

## 2. Required-Reason API Inventory (Exact File & Line Citations)

### 2.1 User Defaults (`NSPrivacyAccessedAPICategoryUserDefaults` — Reason `CA92.1`)

Apple reason **`CA92.1`** authorizes reading and writing app-scoped preferences and state in `UserDefaults.standard` without sharing across unrelated apps.

| File & Lines | Symbol / Pattern | Purpose |
| --- | --- | --- |
| [App/ContentView.swift](../App/ContentView.swift) (`L39-L63`) | `@AppStorage(ShaleSettingsKeys.*)` (25 keys) | Binds workspace defaults (view mode, outline visibility, toolbar style, theme, typography, reading width, line spacing, preview style, streaming repair, external reload policy, macOS floating window & vibrancy settings). |
| [App/ShaleSettings.swift](../App/ShaleSettings.swift) (`L96-L123`) | `@AppStorage(ShaleSettingsKeys.*)` (25 keys) | Settings UI bindings mirroring the same `ShaleSettingsKeys` keys. |
| [App/ShaleConfigStore.swift](../App/ShaleConfigStore.swift) (`L253`, `L287`, `L326`) | `UserDefaults.standard`, `UserDefaults.didChangeNotification` | Bidirectional sync between `UserDefaults.standard` and `~/.config/shale/config.json` (macOS) or `Application Support/Shale/config.json` (sandboxed fallback). |
| [App/IOSDocumentSession.swift](../App/IOSDocumentSession.swift) (`L115`, `L117`, `L127`, `L587`) | `UserDefaults.standard` | Stores up to 10 iOS/iPadOS recent-document bookmark entries under key `shale.recentFiles` (`RecentFilesStore`) and reads `ShaleSettingsKeys.externalReloadBehavior`. |

**Verdict:** `CA92.1` in [App/PrivacyInfo.xcprivacy](../App/PrivacyInfo.xcprivacy) accurately covers every `UserDefaults` access. If a future App Group (`group.com.andrewbierman.shale`) is added for WidgetKit or App Intents (see [widget-shortcuts-spec.md](widget-shortcuts-spec.md)), add reason **`1C8F.1`** alongside `CA92.1` in both the host app and widget extension manifests.

### 2.2 File Timestamps (`NSPrivacyAccessedAPICategoryFileTimestamp` — Reason `C617.1`)

Apple reason **`C617.1`** authorizes accessing file timestamps inside the app's own container.

| File & Lines | Symbol / Pattern | Purpose |
| --- | --- | --- |
| [Sources/ShaleCore/DraftStore.swift](../Sources/ShaleCore/DraftStore.swift) (`L57`, `L63-L64`) | `FileManager.default.contentsOfDirectory(at:includingPropertiesForKeys: [.contentModificationDateKey])` and `file.resourceValues(forKeys: [.contentModificationDateKey])` | Orders unowned untitled Markdown drafts by modification time inside `URL.applicationSupportDirectory.appending(path: "Drafts")` ([App/IOSDocumentSession.swift](../App/IOSDocumentSession.swift) `L158-L160`) so a new window adopts the most recent orphaned draft. |

**Non-timestamp `resourceValues` calls audited (no additional reason required):**

| File & Lines | Keys Requested | Assessment |
| --- | --- | --- |
| [Sources/ShaleCore/WikiLinks.swift](../Sources/ShaleCore/WikiLinks.swift) (`L91`, `L104`) | `[.volumeSupportsCaseSensitiveNamesKey]`, `[.isRegularFileKey]` | Queries filesystem case sensitivity and regular-file status for same-folder `[[wiki-link]]` resolution; does not access creation, modification, or access timestamps. |

**Verdict:** `C617.1` in [App/PrivacyInfo.xcprivacy](../App/PrivacyInfo.xcprivacy) accurately covers `DraftStore.adoptNewestDraft`. If future features read modification dates on user-selected external documents outside the app container (for example, Spotlight staleness checks or recent-document sorting by external file mtime), add reason **`DDA9.1`** (display to user) or **`0A2A.1`** (third-party SDK) only if applicable, or **`3B52.1`** (files granted access by the user via document picker).

### 2.3 System Boot Time (`NSPrivacyAccessedAPICategorySystemBootTime`)

No first-party source file calls `ProcessInfo.processInfo.systemUptime`, `mach_absolute_time()`, `mach_continuous_time()`, or POSIX `clock_gettime()`.

The following call sites use Swift's standard library `ContinuousClock` for debounce timing and regex search timeouts:

| File & Lines | Symbol / Pattern | Assessment |
| --- | --- | --- |
| [App/DocumentFind.swift](../App/DocumentFind.swift) (`L32`, `L118-L119`) | `ContinuousClock.Instant`, `ContinuousClock.now`, `ContinuousClock().sleep(until:)` | 120 ms search debounce inside the find inspector. |
| [Sources/ShaleCore/ChangeDebounce.swift](../Sources/ShaleCore/ChangeDebounce.swift) (`L8`, `L16`) | `ContinuousClock.Instant` | Coalesces bursts of `DispatchSourceFileSystemObject` file-watcher events. |
| [Sources/ShaleCore/SourceSearch.swift](../Sources/ShaleCore/SourceSearch.swift) (`L147`) | `ContinuousClock()` | Bounds regular-expression search runtime to prevent catastrophic backtracking stalls. |

Because `ContinuousClock` lives in the OS-supplied Swift Concurrency runtime (`libswift_Concurrency.dylib`) rather than emitting direct `systemUptime` / `mach_absolute_time` symbol references from Shale's binary, App Store Connect ITMS-91053 does not require `NSPrivacyAccessedAPICategorySystemBootTime`. If any future code invokes `ProcessInfo.processInfo.systemUptime` or `mach_absolute_time()` directly, declare **`35F9.1`**.

### 2.4 Disk Space (`NSPrivacyAccessedAPICategoryDiskSpace`)

Zero references across `App/`, `Sources/ShaleCore/`, and `QuickLookExtension/`. No declaration required.

### 2.5 Active Keyboards (`NSPrivacyAccessedAPICategoryActiveKeyboards`)

Zero references to `UITextInputMode.activeInputModes` across `App/`, `Sources/ShaleCore/`, and `QuickLookExtension/`. No declaration required.

---

## 3. `ShaleQuickLook` Extension Assessment

[project.yml](../project.yml) (`L112-L146`) defines the macOS Quick Look app extension target `ShaleQuickLook` (`com.andrewbierman.shale.quicklook`):

- **Sources:** `QuickLookExtension/` (excluding `ShaleQuickLook.entitlements` and `Info.plist`), `App/OutlinePreview.swift`, and `App/ShaleCodeBlockStyle.swift`.
- **Direct API audit:**
  - [QuickLookExtension/PreviewViewController.swift](../QuickLookExtension/PreviewViewController.swift) reads at most `128 KiB` via `FileHandle(forReadingFrom: url)` (`L55-L58`), decodes UTF-8/UTF-16 via `MarkdownText`, parses headings via `OutlineParser.parse`, and hosts `OutlinePreview` in an `NSHostingController`.
  - Neither `PreviewViewController.swift`, `OutlinePreview.swift`, nor `ShaleCodeBlockStyle.swift` accesses `UserDefaults`, `@AppStorage`, file timestamps, boot time, disk space, or active keyboards.
- **Static linkage nuance (`ShaleCore`):** `ShaleQuickLook` depends on `package: ShaleCore`. Although `ShaleCore` contains `DraftStore.swift` (which reads `.contentModificationDateKey`), `PreviewViewController` never references `DraftStore`, so Release dead-code stripping (`DEAD_CODE_STRIPPING = YES`) strips `DraftStore` from `ShaleQuickLook.appex`.
- **Manifest bundled:** [QuickLookExtension/PrivacyInfo.xcprivacy](../QuickLookExtension/PrivacyInfo.xcprivacy) is included automatically by `project.yml`'s `QuickLookExtension` source glob (the same mechanism that bundles `App/PrivacyInfo.xcprivacy` into `Shale`). It explicitly declares `NSPrivacyTracking = false`, `NSPrivacyTrackingDomains = []`, `NSPrivacyCollectedDataTypes = []`, and `NSPrivacyAccessedAPITypes = []`.
- **Verification note:** If an App Store Connect upload ever flags ITMS-91053 on `ShaleQuickLook.appex` due to unstripped `ShaleCore` symbols referencing `contentModificationDateKey`, move `DraftStore` behind an app-only library target or confirm `DEAD_CODE_STRIPPING = YES` in Release rather than declaring an unused `C617.1` reason in the extension.

---

## 4. Third-Party Swift Package Dependencies

All dependencies pinned in [Package.resolved](../Package.resolved) and [Package.swift](../Package.swift) / [project.yml](../project.yml):

| Package | Version | Used By | Privacy / Network Profile |
| --- | --- | --- | --- |
| `swift-markdown` (`swiftlang/swift-markdown`) | `0.6.0` | `ShaleCore` | Pure in-memory CommonMark/GFM parser; no network, no required-reason APIs. |
| `swift-cmark` (`swiftlang/swift-cmark`) | `0.9.0` | `swift-markdown` | C Markdown AST parser; no network, no required-reason APIs. |
| `HighlightSwift` (`appstefan/HighlightSwift`) | `1.2.0` | `ShaleCore` | Local JavaScriptCore syntax highlighter using bundled highlight.js; zero network calls. |
| `Textual` (`gonzalezreal/textual`) | `0.5.0` | `Shale`, `ShaleQuickLook` | Native SwiftUI rich text renderer. Fetches remote `https` images via `URLSession` only when a Markdown document explicitly embeds a remote image URL (blocked on sandboxed macOS builds). |
| `swiftui-math` (`gonzalezreal/swiftui-math`) | `0.1.0` | `Textual` | Pure on-device LaTeX math layout and rendering. |
| `MermaidKit` (`2389-research/MermaidKit`, product `MermaidRender`) | `2.13.0` | `Shale`, `ShaleQuickLook` | Pure Swift/CoreGraphics Mermaid diagram renderer (no `WKWebView`, no network). |
| `swift-concurrency-extras` (`pointfreeco/swift-concurrency-extras`) | `1.4.3` | Transitive (`Textual`) | Concurrency synchronization primitives; no required-reason APIs. |

None of these packages appear on Apple's list of commonly used third-party SDKs requiring signed XCFramework privacy manifests, and none perform analytics, telemetry, or cross-app tracking.

---

## 5. Sandbox, Network & App Privacy Questionnaire Alignment

- **macOS App Sandbox** ([App/Shale.entitlements](../App/Shale.entitlements)): enables `app-sandbox`, `files.bookmarks.app-scope`, `files.user-selected.read-write`, and `print`. Intentionally omits `com.apple.security.network.client` (enforced by [Scripts/check-docs-and-packaging.sh](../Scripts/check-docs-and-packaging.sh)).
- **macOS Quick Look Sandbox** ([QuickLookExtension/ShaleQuickLook.entitlements](../QuickLookExtension/ShaleQuickLook.entitlements)): enables `app-sandbox` and `files.user-selected.read-only` only.
- **iOS/iPadOS Linked Images:** As disclosed in [docs/PRIVACY.md](PRIVACY.md) and [fastlane/metadata/en-US/review_information/notes.txt](../fastlane/metadata/en-US/review_information/notes.txt), opening a document containing an `https://` image URL in Preview (or Split Preview) causes the preview renderer to fetch that user-authored URL. Shale operates no backend, receives no image requests, collects zero personal data, and sets no ATS exceptions.
- **App Store Connect Privacy Nutrition Label:** **Data Not Collected** (all categories answered **No**), consistent with both privacy manifests and [https://biermancollective.com/privacy-policy](https://biermancollective.com/privacy-policy).

---

## 6. Re-Audit Verification Commands

```sh
plutil -lint App/PrivacyInfo.xcprivacy QuickLookExtension/PrivacyInfo.xcprivacy
python3 Scripts/validate_store_metadata.py
python3 -m unittest discover -s Scripts -p 'test_validate_*.py'
```
