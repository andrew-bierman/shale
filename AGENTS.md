# AGENTS.md

## Project Overview

Shale is a free, MIT-licensed native SwiftUI Markdown viewer and editor for macOS, iPadOS, and iOS. It is strictly file-based (`.md` / `.markdown` via `DocumentGroup`) with zero note-taking/vault/database bloat.

## Build & Test Commands

Run heavy commands under `nice -n 10` and keep XcodeGen as the source of truth for `Shale.xcodeproj`:

```sh
# SwiftPM unit tests
nice -n 10 swift test

# Regenerate Xcode project from project.yml
xcodegen generate

# macOS unsigned build
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'platform=macOS' -jobs 3 CODE_SIGNING_ALLOWED=NO build

# iOS / iPadOS Simulator unsigned build
nice -n 10 xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'generic/platform=iOS Simulator' -jobs 3 CODE_SIGNING_ALLOWED=NO build
```

## Coding Conventions

- **Swift 6 strict concurrency**: All `ShaleCore` types must be `Sendable` and compile with zero warnings.
- **Platform parity**: Every UI feature must work cleanly on macOS, iPadOS (Split View, Stage Manager multi-window, hardware keyboard shortcuts), and iOS.
- **No vault bloat**: Never add proprietary databases, workspace vaults, or sync daemons. Files on disk are the single source of truth.
- **Pre-1.0 SemVer**: Keep `MARKETING_VERSION` (`project.yml`) and `CFBundleShortVersionString` (`App/Info.plist`) in sync and strictly `< 1.0.0` (`0.MINOR.PATCH` only — minor/patch bumps only, never `>= 1.0.0`). Verify with `Scripts/check-version.sh`.
- **Commits**: Use Gitmoji prefixes (`✨`, `🐛`, `♻️`, `📝`, `✅`, `🔧`).
- **Branching**: `main` is protected by a PR-only ruleset. Always work on feature branches and merge via PR.

## Beads Workflow

- Prefix: `vl`
- Autonomous Gas City dispatch label: `gasgrid-auto`
