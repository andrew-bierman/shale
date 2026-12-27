# AGENTS.md

## Project Overview

Shale is a free, MIT-licensed native SwiftUI Markdown viewer and editor for macOS, iPadOS, and iOS. It is strictly file-based (`.md` / `.markdown` via `DocumentGroup`) with zero note-taking, vault, or database bloat.

## Build & Test Commands

Run heavy commands under `nice -n 10` and keep `project.yml` as the source of truth for `Shale.xcodeproj`:

```sh
# Pre-1.0 SemVer check
./Scripts/check-version.sh

# SwiftPM unit tests
nice -n 10 swift test

# Regenerate Xcode project from project.yml
xcodegen generate

# macOS unsigned build (arm64)
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'platform=macOS' ARCHS=arm64 ONLY_ACTIVE_ARCH=NO -jobs 3 CODE_SIGNING_ALLOWED=NO build

# iOS / iPadOS Simulator unsigned build
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'generic/platform=iOS Simulator' -jobs 3 CODE_SIGNING_ALLOWED=NO build

# Regenerate app icons from assets/shale-mark.png
swift Scripts/generate-icons.swift
```

## Coding Conventions

- **Swift 6 strict concurrency**: All `ShaleCore` types must be `Sendable` and compile with zero warnings.
- **Platform parity**: Every UI feature must work cleanly on macOS, iPadOS (Split View, Stage Manager multi-window, hardware keyboard shortcuts), and iOS.
- **Pure native**: Never add `WKWebView` or new JavaScript runtimes into the preview/editor pipeline (HighlightSwift's bundled `highlight.js` in an on-device `JSContext` is the one exception).
- **Native SwiftUI**: Build every screen from system containers: `NavigationStack` (`NavigationSplitView` for sidebars), `.toolbar`, `Menu`, `.sheet`, and `Form`/`Section`. Never add sticky or pinned custom headers outside a `ScrollView`/`List`, including `VStack` header rows above content and `safeAreaInset(edge: .top)` bars; titles and actions belong in the navigation bar or toolbar.
- **iPhone Duo & Vertical Bars**: Never hide action bars with `.toolbar(.hidden, ...)` or add hand-built bottom/overlay action bars; give every toolbar/sheet `Button` both a title and SF Symbol (`Button("Title", systemImage: ...)`), gate iOS 27.0/27.1+ vertical-bar APIs with `#if compiler(>=6.4)` + `#available(iOS 27.0/27.1, *)`, and apply `.toolbarVerticalBehavior(.disabled)` / `.axisBehavior(.horizontalOnly)` where needed. Verify iOS UI PRs with an `iPhone Duo` Simulator build on `macmini-andrew` (see [REVIEW.md](REVIEW.md)).
- **No vault bloat**: Never add proprietary databases, workspace vaults, or sync daemons. Files on disk are the single source of truth.
- **Versions**: Never edit a version. `MARKETING_VERSION` and `CFBundleShortVersionString` read `0.0.0` on `main`, and CI fails a pull request that changes them. A merge to `main` tags the next `vX.Y.Z` from its commits (`.github/workflows/version.yml`) and starts TestFlight on the tag when the app changed. To choose a number, raise `start` in `.github/version.json`, always below `1.0.0`; if nothing in the app changed with it, start the build by hand (`gh workflow run testflight.yml --ref vX.Y.Z`). Start App Store submissions on a tag. `./Scripts/check-version.sh` checks that the version and build fields agree.
- **Archive permissions**: Run Release `xcodebuild archive` / `-exportArchive` with `umask 022` so App Store Connect `.pkg` contents are world-readable.
- **Commits**: Use Gitmoji prefixes (`✨`, `🐛`, `♻️`, `📝`, `📸`, `🎨`, `🔖`, `🔧`).
- **Branching**: `main` is protected by a PR-only ruleset. Always work on feature branches and merge via PR.
