#!/usr/bin/env bash
set -euo pipefail

export TMPDIR="${TMPDIR:-$HOME/.cache/shale/tmp}"
mkdir -p "$TMPDIR"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FIXTURE="$ROOT/docs/fixtures/e2e-fixture.md"
MODE="default"
WORK_DIRS=()

cleanup() {
  local dir
  for dir in "${WORK_DIRS[@]+"${WORK_DIRS[@]}"}"; do
    if [[ -n "$dir" && -d "$dir" ]]; then
      rm -rf "$dir"
    fi
  done
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage: Scripts/verify-local.sh [--preflight-only | --ql-smoke | --help]

Modes:
  (default)         Run preflight checks, verify Xcode.app + SwiftUIMacros availability,
                    then run swift test and unsigned macOS + iOS Simulator builds.
  --preflight-only  Run version check, E2E fixture validation, and isolated xcodegen + plutil lint.
  --ql-smoke        Run qlmanage thumbnail smoke test against docs/fixtures/e2e-fixture.md.
  --help            Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --preflight-only)
      MODE="preflight"
      shift
      ;;
    --ql-smoke)
      MODE="ql-smoke"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

validate_fixture() {
  if [[ ! -f "$FIXTURE" ]]; then
    echo "error: missing fixture file: $FIXTURE" >&2
    exit 1
  fi

  local missing=0
  if ! grep -Eq '^# ' "$FIXTURE"; then
    echo "error: fixture missing H1 heading (# ...)" >&2
    missing=1
  fi
  if ! grep -Eq '^\|.*\|$' "$FIXTURE" || ! grep -Eq '^\|[[:space:]]*:?---' "$FIXTURE"; then
    echo "error: fixture missing GFM table" >&2
    missing=1
  fi
  if ! grep -Eq '^```swift$' "$FIXTURE"; then
    echo "error: fixture missing fenced swift code block" >&2
    missing=1
  fi
  if ! grep -Eq '^- \[ \] ' "$FIXTURE"; then
    echo "error: fixture missing unchecked task item (- [ ] ...)" >&2
    missing=1
  fi
  if ! grep -Eq '^> \[!NOTE\]' "$FIXTURE"; then
    echo "error: fixture missing GitHub alert (> [!NOTE])" >&2
    missing=1
  fi
  if ! grep -Eq '^```mermaid$' "$FIXTURE" || ! grep -Eq '^[[:space:]]*flowchart ' "$FIXTURE"; then
    echo "error: fixture missing mermaid flowchart" >&2
    missing=1
  fi

  if [[ "$missing" -ne 0 ]]; then
    exit 1
  fi

  echo "ok: E2E fixture S1-S8 sections verified ($FIXTURE)"
}

prepare_isolated_project_dir() {
  local prefix="$1"
  local tmp_dir
  tmp_dir="$(mktemp -d "$TMPDIR/${prefix}.XXXXXX")"
  WORK_DIRS+=("$tmp_dir")

  cp "$ROOT/project.yml" "$tmp_dir/project.yml"
  cp -R "$ROOT/App" "$tmp_dir/App"
  cp -R "$ROOT/QuickLookExtension" "$tmp_dir/QuickLookExtension"
  ln -s "$ROOT/Sources" "$tmp_dir/Sources"
  ln -s "$ROOT/Tests" "$tmp_dir/Tests"
  ln -s "$ROOT/Package.swift" "$tmp_dir/Package.swift"
  if [[ -f "$ROOT/Package.resolved" ]]; then
    ln -s "$ROOT/Package.resolved" "$tmp_dir/Package.resolved"
  fi
  if [[ -d "$ROOT/assets" ]]; then
    ln -s "$ROOT/assets" "$tmp_dir/assets"
  fi

  printf '%s\n' "$tmp_dir"
}

run_isolated_xcodegen() {
  if ! command -v xcodegen >/dev/null 2>&1; then
    echo "error: xcodegen is required for preflight" >&2
    exit 1
  fi

  local tmp_proj
  tmp_proj="$(prepare_isolated_project_dir "shale-xcodegen")"

  (
    cd "$tmp_proj"
    nice -n 10 xcodegen generate >/dev/null
    plutil -lint "$tmp_proj/QuickLookExtension/Info.plist"
  )
  echo "ok: isolated xcodegen generate and QuickLookExtension/Info.plist plutil -lint passed"
}

run_preflight() {
  "$ROOT/Scripts/check-version.sh"
  validate_fixture
  run_isolated_xcodegen
}

run_ql_smoke() {
  validate_fixture
  if ! command -v qlmanage >/dev/null 2>&1; then
    echo "error: qlmanage not found" >&2
    exit 1
  fi

  local ql_out="$TMPDIR/ql-smoke"
  rm -rf "$ql_out"
  mkdir -p "$ql_out"
  WORK_DIRS+=("$ql_out")

  echo "running: qlmanage -t -s 512 -o \"$ql_out\" \"$FIXTURE\""
  qlmanage -t -s 512 -o "$ql_out" "$FIXTURE"

  local thumb_count
  thumb_count="$(find "$ql_out" -maxdepth 1 -type f | wc -l | tr -d ' ')"
  echo "ok: qlmanage smoke finished (generated $thumb_count thumbnail file(s) in $ql_out)"
}

check_xcode_and_macros() {
  local dev_dir=""
  dev_dir="$(xcode-select -p 2>/dev/null || true)"

  if ! /usr/bin/xcodebuild -version >/dev/null 2>&1; then
    echo "error: Xcode.app is required for swift test (SwiftUIMacros/PreviewsMacros) and xcodebuild." >&2
    echo "diagnostic: active developer directory is '${dev_dir:-unset}' (CommandLineTools-only host or Xcode.app not selected)." >&2
    echo "hint: install Xcode.app and run 'sudo xcode-select -s /Applications/Xcode.app/Contents/Developer'." >&2
    exit 2
  fi

  local swiftui_macros=""
  if [[ -n "$dev_dir" ]]; then
    swiftui_macros="$(find "$dev_dir" -maxdepth 7 -name '*SwiftUIMacros*' 2>/dev/null | head -n1 || true)"
  fi
  if [[ -z "$swiftui_macros" ]]; then
    echo "error: Xcode.app SwiftUIMacros plugin not found under '${dev_dir:-unset}'." >&2
    echo "diagnostic: Xcode.app with SwiftUIMacros/PreviewsMacros is required for swift test and xcodebuild." >&2
    exit 2
  fi

  echo "ok: Xcode detected ($(/usr/bin/xcodebuild -version | tr '\n' ' ' | sed 's/[[:space:]]*$//')), SwiftUIMacros=$swiftui_macros"
}

run_full_build_and_test() {
  check_xcode_and_macros

  (
    cd "$ROOT"
    nice -n 10 swift test
  )

  local tmp_build
  tmp_build="$(prepare_isolated_project_dir "shale-xcodebuild")"

  (
    cd "$tmp_build"
    nice -n 10 xcodegen generate
    nice -n 10 /usr/bin/xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'platform=macOS' ARCHS=arm64 ONLY_ACTIVE_ARCH=NO -jobs 3 CODE_SIGNING_ALLOWED=NO build
    nice -n 10 /usr/bin/xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'generic/platform=iOS Simulator' -jobs 3 CODE_SIGNING_ALLOWED=NO build
  )
}

case "$MODE" in
  preflight)
    run_preflight
    ;;
  ql-smoke)
    run_ql_smoke
    ;;
  default)
    run_preflight
    run_full_build_and_test
    ;;
esac
