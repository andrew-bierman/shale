#!/usr/bin/env bash
set -euo pipefail

export TMPDIR="${TMPDIR:-$HOME/.cache/shale/tmp}"
mkdir -p "$TMPDIR"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="$(mktemp -d "$TMPDIR/shale-core-clt.XXXXXX")"

cleanup() {
  if [[ -n "${WORK_DIR:-}" && -d "$WORK_DIR" ]]; then
    rm -rf "$WORK_DIR"
  fi
}
trap cleanup EXIT

TEST_MAIN="$WORK_DIR/main.swift"
TEST_BIN="$WORK_DIR/shale-core-clt-tests"

cat >"$TEST_MAIN" <<'SWIFT'
import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func runShaleConfigTests() throws {
    let defaults = ShaleConfig()
    expect(defaults.defaultViewMode == "Inline", "defaultViewMode should default to Inline")
    expect(defaults.fontSize == 15, "fontSize should default to 15")
    expect(defaults.repairStreamingMarkdown == true, "repairStreamingMarkdown should default to true")

    var custom = ShaleConfig()
    custom.defaultViewMode = "Editor"
    custom.fontSize = 18
    custom.showWordCountFooter = false
    custom.titleBarStyle = TitleBarStyle.frosted.rawValue

    let encoded = try custom.encodedJSON()
    let decoded = try ShaleConfig.decode(encoded)
    expect(decoded == custom, "ShaleConfig JSON round-trip should preserve all fields")

    let partialJSON = Data(#"{"theme": "Nord", "fontSize": 17}"#.utf8)
    let partial = try ShaleConfig.decode(partialJSON)
    expect(partial.theme == "Nord", "partial JSON should override theme")
    expect(partial.fontSize == 17, "partial JSON should override fontSize")
    expect(partial.defaultViewMode == defaults.defaultViewMode, "partial JSON should fall back to defaultViewMode")
    expect(partial.repairStreamingMarkdown == defaults.repairStreamingMarkdown, "partial JSON should fall back to repairStreamingMarkdown")
}

private func runMarkdownStreamRepairTests() {
    expect(MarkdownStreamRepair.repair("") == "", "empty markdown should remain empty")

    let unclosedFence = "```swift\nlet x = 1"
    expect(
        MarkdownStreamRepair.repair(unclosedFence) == "```swift\nlet x = 1\n```",
        "unclosed code fence should be temporarily closed"
    )

    let closedFence = "```swift\nlet x = 1\n```"
    expect(
        MarkdownStreamRepair.repair(closedFence) == closedFence,
        "closed code fence should remain unchanged"
    )

    let unclosedMath = "$$\nx^2 + y^2"
    expect(
        MarkdownStreamRepair.repair(unclosedMath) == "$$\nx^2 + y^2\n$$",
        "unclosed display math should be temporarily closed"
    )

    let unclosedBold = "Hello **world"
    expect(
        MarkdownStreamRepair.repair(unclosedBold) == "Hello **world**",
        "unclosed bold delimiter should be closed"
    )

    let unclosedInlineCode = "Run `swift test"
    expect(
        MarkdownStreamRepair.repair(unclosedInlineCode) == "Run `swift test`",
        "unclosed inline code should be closed"
    )

    let unclosedLink = "See [Shale](https://example.com"
    expect(
        MarkdownStreamRepair.repair(unclosedLink) == "See [Shale](https://example.com)",
        "unclosed link destination should be closed"
    )

    let balanced = "# Title\n\nParagraph with **bold** and `code`."
    expect(
        MarkdownStreamRepair.repair(balanced) == balanced,
        "balanced markdown should remain unchanged"
    )
}

private func runExternalFileSyncPolicyTests() {
    expect(
        ExternalFileSyncPolicy.evaluate(
            lastDiskText: "v1",
            currentText: "v1",
            incomingDiskText: "v1"
        ) == .unchanged,
        "identical disk and editor state should be unchanged"
    )

    expect(
        ExternalFileSyncPolicy.evaluate(
            lastDiskText: "v1",
            currentText: "edited",
            incomingDiskText: "v1"
        ) == .unchanged,
        "incoming matching lastDiskText should be unchanged even with local edits"
    )

    expect(
        ExternalFileSyncPolicy.evaluate(
            lastDiskText: "v1",
            currentText: "edited",
            incomingDiskText: "edited"
        ) == .unchanged,
        "incoming matching currentText should be unchanged"
    )

    expect(
        ExternalFileSyncPolicy.evaluate(
            lastDiskText: "v1",
            currentText: "v1",
            incomingDiskText: "v2"
        ) == .reload("v2"),
        "clean editor with new disk text should reload"
    )

    expect(
        ExternalFileSyncPolicy.evaluate(
            lastDiskText: "v1",
            currentText: "local edit",
            incomingDiskText: "external edit"
        ) == .conflict(diskText: "external edit"),
        "divergent local and disk edits should report conflict"
    )
}

do {
    try runShaleConfigTests()
    runMarkdownStreamRepairTests()
    runExternalFileSyncPolicyTests()
    print("ok: ShaleCore CLT Swift 6 verification passed (ShaleConfig, MarkdownStreamRepair, ExternalFileSyncPolicy)")
} catch {
    fputs("FAIL: unexpected error: \(error)\n", stderr)
    exit(1)
}
SWIFT

DEVELOPER_DIR=/Library/Developer/CommandLineTools swiftc \
  -swift-version 6 \
  -warnings-as-errors \
  -o "$TEST_BIN" \
  "$ROOT/Sources/ShaleCore/ShaleConfig.swift" \
  "$ROOT/Sources/ShaleCore/MarkdownStreamRepair.swift" \
  "$ROOT/Sources/ShaleCore/ExternalFileSyncPolicy.swift" \
  "$TEST_MAIN"

"$TEST_BIN"
