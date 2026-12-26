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
Usage: Scripts/verify-local.sh [--preflight-only | --ql-smoke | --audit | --help]

Modes:
  (default)         Run preflight checks, verify Xcode.app + SwiftUIMacros availability,
                    then run swift test and unsigned macOS + iOS Simulator builds.
  --preflight-only  Run version check, E2E fixture validation, plist lint, and isolated xcodegen.
  --ql-smoke        Run qlmanage thumbnail smoke test against docs/fixtures/e2e-fixture.md.
  --audit           Run preflight checks, docs/packaging audit, and CLT Swift 6 core verification.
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
    --audit)
      MODE="audit"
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
  if [[ -d "$ROOT/UITests" ]]; then
    ln -s "$ROOT/UITests" "$tmp_dir/UITests"
  fi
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

  local plist
  for plist in \
    "App/Info.plist" \
    "App/Shale.entitlements" \
    "QuickLookExtension/ShaleQuickLook.entitlements" \
    "App/PrivacyInfo.xcprivacy" \
    "App/ExportOptions-AppStore.plist"; do
    plutil -lint "$ROOT/$plist"
  done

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
  if [[ "$thumb_count" -eq 0 ]]; then
    echo "error: qlmanage produced no thumbnail" >&2
    exit 1
  fi
  echo "ok: qlmanage smoke finished (generated $thumb_count thumbnail file(s) in $ql_out)"
}

check_xcode_and_macros() {
  local dev_dir=""
  dev_dir="$(xcode-select -p 2>/dev/null || true)"
  local xcode_version=""

  if [[ "$dev_dir" != *.app/Contents/Developer* ]] || ! xcode_version="$(/usr/bin/python3 -c '
import subprocess, sys
try:
    res = subprocess.run(["/usr/bin/xcodebuild", "-version"], capture_output=True, text=True, timeout=10)
    if res.returncode != 0:
        sys.exit(res.returncode)
    print(" ".join(res.stdout.splitlines()).strip())
except Exception:
    sys.exit(1)
' 2>/dev/null)"; then
    echo "error: Xcode.app is required for swift test (SwiftUIMacros/PreviewsMacros) and xcodebuild." >&2
    echo "diagnostic: active developer directory is '${dev_dir:-unset}' (CommandLineTools-only host, Xcode.app not selected, or Xcode license/first-launch incomplete)." >&2
    echo "hint: install Xcode.app, run 'sudo xcode-select -s /Applications/Xcode.app/Contents/Developer', and run 'sudo xcodebuild -license accept'." >&2
    exit 2
  fi

  echo "ok: Xcode detected (${xcode_version}), developerDir=$dev_dir"
}

run_full_build_and_test() {
  check_xcode_and_macros

  (
    cd "$ROOT"
    nice -n 10 swift test
  )

  local tmp_build derived_data
  tmp_build="$(prepare_isolated_project_dir "shale-xcodebuild")"
  derived_data="$TMPDIR/shale-xcode-derived"
  mkdir -p "$derived_data"

  (
    cd "$tmp_build"
    nice -n 10 xcodegen generate
    nice -n 10 /usr/bin/xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'platform=macOS' ARCHS=arm64 ONLY_ACTIVE_ARCH=NO -jobs 3 CODE_SIGNING_ALLOWED=NO -derivedDataPath "$derived_data" build
    nice -n 10 /usr/bin/xcodebuild -project Shale.xcodeproj -scheme Shale -destination 'generic/platform=iOS Simulator' -jobs 3 CODE_SIGNING_ALLOWED=NO -derivedDataPath "$derived_data" build
  )
}

case "$MODE" in
  preflight)
    run_preflight
    ;;
  ql-smoke)
    run_ql_smoke
    ;;
  audit)
    run_preflight
    "$ROOT/Scripts/check-docs-and-packaging.sh"
    "$ROOT/Scripts/verify-core-clt.sh"
    ;;
  default)
    run_preflight
    run_full_build_and_test
    ;;
esac
