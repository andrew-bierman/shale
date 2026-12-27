# Contributing to Shale

Thank you for your interest in contributing to **Shale**!

## Development Setup

- **macOS 15+** with Xcode 16+ (or Xcode 26+)
- **XcodeGen** (`brew install xcodegen`)

```sh
# 1. Check Pre-1.0 SemVer
./Scripts/check-version.sh

# 2. Run core unit tests
swift test

# 3. Generate Shale.xcodeproj from project.yml
xcodegen generate

# 4. Build macOS and iOS Simulator targets
xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'platform=macOS' ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## Architecture

- `Sources/ShaleCore/` — Swift 6 library (`MarkdownDocument`, `PreviewSegmenter`, `MarkdownStreamRepair`, `EditorFolding`, `OutlineParser`, `TaskListEditor`, `AlertParser`, `ShaleConfig`, exporters).
- `Tests/ShaleCoreTests/` — Swift Testing unit test suite.
- `App/` — Universal macOS / iPadOS / iOS SwiftUI `DocumentGroup` app.
- `QuickLookExtension/` — macOS `QLPreviewingController` extension (`ShaleQuickLook`).
- `Scripts/generate-icons.swift` — Swift gradient icon generator producing transparent macOS squircle icons and opaque iOS icons from `assets/shale-mark.png`.
- `project.yml` — XcodeGen specification generating `Shale.xcodeproj`.

## Guidelines

1. **Platform parity:** Every change must compile cleanly on both `platform=macOS` and `generic/platform=iOS Simulator` with Swift 6 strict concurrency (`SWIFT_STRICT_CONCURRENCY: complete`).
2. **Pure native:** Do not introduce `WKWebView` or new JavaScript runtimes into the preview/editor pipeline (HighlightSwift's bundled `highlight.js` in an on-device `JSContext` is the one exception).
3. **Project generation:** Edit `project.yml` rather than hand-editing `Shale.xcodeproj/project.pbxproj`, and run `xcodegen generate` to verify.
4. **Versions:** Never edit one. Merging to `main` tags the next version, which stays below `1.0.0` (`0.MINOR.PATCH`); `./Scripts/check-version.sh` checks that the fields agree.
5. **Testing:** Keep parsing, formatting, folding, and config logic in `Sources/ShaleCore/` with unit tests in `Tests/ShaleCoreTests/`.
6. **UI tests:** CI runs every class in `UITests/`, on iPhone and iPad simulators and on macOS. Do not filter the list or skip a test to get a job green.
7. **App Icons:** Edit `IconStyle` in `Scripts/generate-icons.swift` and run `swift Scripts/generate-icons.swift` to regenerate macOS and iOS icons from `assets/shale-mark.png`.
