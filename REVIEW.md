# Review policy

## SwiftUI iPhone Duo & adaptive vertical-bar gate

Apply these checks on every change touching SwiftUI views, toolbars, navigation chrome, or iOS sheets. Treat every unmet or unverified item as **Important (P1)**:

- **No hidden bars or hand-built action bars:** Do not use `.toolbar(.hidden, ...)` to hide a bar that holds actions, and do not add hand-built bottom, top, or overlay action bars outside system chrome. Use system `.toolbar` with semantic placements (`.bottomBar`, `.topBarPinnedTrailing`, `ToolbarOverflowMenu`, `.defaultTabBarPlacement(.sidebar)`, `.visibilityPriority(.high)`).
- **Title + SF Symbol on every toolbar action:** Every toolbar `Button` — including sheet `Done`, cancel, and confirmation actions — must use `Button("Title", systemImage: ...)` (or supply both a title and SF Symbol) so iOS 27.1+ vertical bars render icons and labels cleanly.
- **Dual-SDK compile gating:** Gate iOS 27.0/27.1+ adaptive vertical-bar APIs (`.topBarPinnedTrailing`, `ToolbarOverflowMenu`, `.toolbarVerticalCompressionBehavior`, `.toolbarVerticalBehavior(.disabled)`, `.axisBehavior(.horizontalOnly)`, `.visibilityPriority(.high)`) with `#if compiler(>=6.4)` (or `#if canImport(SwiftUI, _version: 8.1)`) plus `#available(iOS 27.0, *)` / `#available(iOS 27.1, *)` so Xcode 26.5 CI and macOS/older-iOS fallbacks compile cleanly.
- **Sheet & wide-control adaptation:** Apply `.toolbarVerticalBehavior(.disabled)` on single-button or search-bar sheets (e.g., Outline, Settings, Command Palette), `.axisBehavior(.horizontalOnly)` on wide mode pickers or search text fields, and keep iOS split-view column widths unbounded.
- **Required verification evidence:** PRs changing SwiftUI UI must include `swift test` and a passing `iPhone Duo` Simulator `xcodebuild` build (`Shale.xcodeproj`, scheme `Shale`) on `macmini-andrew` (Xcode 27.3 / iOS 27.3 SDK). Flag missing simulator build proof as unverified.
