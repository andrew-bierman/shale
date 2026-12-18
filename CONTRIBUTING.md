# Contributing to Shale

Thank you for your interest in contributing to **Shale**!

## Development Setup

- **macOS 15+** with Xcode 16+ (or Xcode 26+)
- **XcodeGen** (`brew install xcodegen`)

```sh
# 1. Run core unit tests
nice -n 10 swift test

# 2. Generate Shale.xcodeproj from project.yml
xcodegen generate

# 3. Build macOS and iOS Simulator targets
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'platform=macOS' ARCHS=arm64 ONLY_ACTIVE_ARCH=NO -jobs 3 CODE_SIGNING_ALLOWED=NO build
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'generic/platform=iOS Simulator' -jobs 3 CODE_SIGNING_ALLOWED=NO build
```

## Guidelines

1. **Platform parity:** Every change must compile cleanly on both `platform=macOS` and `generic/platform=iOS Simulator` with Swift 6 strict concurrency (`SWIFT_STRICT_CONCURRENCY: complete`).
2. **Pure native:** Do not introduce `WKWebView` or JavaScript runtimes into the preview/editor pipeline.
3. **Project generation:** Edit `project.yml` rather than hand-editing `Shale.xcodeproj/project.pbxproj`, and run `xcodegen generate` to verify.
4. **Pre-1.0 SemVer:** Versions stay below `1.0.0` (`0.MINOR.PATCH`); `./Scripts/check-version.sh` enforces this.
5. **Testing:** Keep parsing, formatting, folding, and config logic in `Sources/ShaleCore/` with unit tests in `Tests/ShaleCoreTests/`.
6. **App Icons:** Edit `IconStyle` in `Scripts/generate-icons.swift` and run `swift Scripts/generate-icons.swift` to regenerate macOS and iOS icons from `assets/shale-mark.png`.
