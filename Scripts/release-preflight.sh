#!/usr/bin/env bash
set -euo pipefail

export TMPDIR="${TMPDIR:-$HOME/.cache/shale/tmp}"
mkdir -p "$TMPDIR"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PREFLIGHT_TMP="$(mktemp -d "$TMPDIR/shale-preflight.XXXXXX")"
trap 'rm -rf "$PREFLIGHT_TMP"' EXIT

passed=0
failed=0

record_pass() {
  echo "[PASS] $1"
  passed=$((passed + 1))
}

record_fail() {
  echo "[FAIL] $1" >&2
  failed=$((failed + 1))
}

check_plist_value() {
  local file="$1"
  local key_path="$2"
  local expected="$3"
  local actual
  actual="$(/usr/libexec/PlistBuddy -c "Print :$key_path" "$ROOT/$file" 2>/dev/null || true)"
  if [[ "$actual" == "$expected" ]]; then
    record_pass "$file:$key_path == $expected"
  else
    record_fail "$file:$key_path expected '$expected', got '${actual:-<missing>}'"
  fi
}

check_screenshots() {
  local rel_dir="$1"
  local expected_w="$2"
  local expected_h="$3"
  local dir="$ROOT/$rel_dir"

  if [[ ! -d "$dir" ]]; then
    record_fail "missing screenshot directory: $rel_dir"
    return
  fi

  local files=()
  local f
  while IFS= read -r -d '' f; do
    files+=("$f")
  done < <(find "$dir" -maxdepth 1 -type f -name '*.png' -print0 | sort -z)

  if (( ${#files[@]} == 0 )); then
    record_fail "no PNG screenshots found in $rel_dir"
    return
  fi

  local dim_w dim_h
  for f in "${files[@]}"; do
    dim_w="$(sips -g pixelWidth "$f" 2>/dev/null | awk '/pixelWidth:/ {print $2}')"
    dim_h="$(sips -g pixelHeight "$f" 2>/dev/null | awk '/pixelHeight:/ {print $2}')"
    if [[ "$dim_w" == "$expected_w" && "$dim_h" == "$expected_h" ]]; then
      record_pass "${f#"$ROOT"/} (${dim_w}x${dim_h})"
    else
      record_fail "${f#"$ROOT"/} expected ${expected_w}x${expected_h}, got ${dim_w:-?}x${dim_h:-?}"
    fi
  done
}

# 1. Version & build number consistency
if "$ROOT/Scripts/check-version.sh"; then
  record_pass "Scripts/check-version.sh"
else
  record_fail "Scripts/check-version.sh"
fi

# 2. Plist & entitlement linting
plist_files=(
  "App/Info.plist"
  "App/ExportOptions-AppStore.plist"
  "App/PrivacyInfo.xcprivacy"
  "App/Shale.entitlements"
  "QuickLookExtension/ShaleQuickLook.entitlements"
)
for plist in "${plist_files[@]}"; do
  if plutil -lint "$ROOT/$plist" >/dev/null 2>&1; then
    record_pass "plutil -lint $plist"
  else
    record_fail "plutil -lint $plist"
  fi
done

# 3. Required App Store Connect plist keys
check_plist_value "App/Info.plist" "ITSAppUsesNonExemptEncryption" "false"
check_plist_value "App/PrivacyInfo.xcprivacy" "NSPrivacyTracking" "false"
check_plist_value "App/ExportOptions-AppStore.plist" "method" "app-store-connect"
check_plist_value "App/ExportOptions-AppStore.plist" "signingStyle" "automatic"

# 4. AppIcon Contents.json & referenced PNG files
icon_dir="$ROOT/App/Assets.xcassets/AppIcon.appiconset"
if /usr/bin/python3 - "$icon_dir" <<'PY'
import json
import os
import sys

icon_dir = sys.argv[1]
contents_path = os.path.join(icon_dir, "Contents.json")
with open(contents_path, "r", encoding="utf-8") as fh:
    data = json.load(fh)

images = data.get("images", [])
if not images:
    print("error: Contents.json has no images", file=sys.stderr)
    sys.exit(1)

missing = []
for entry in images:
    filename = entry.get("filename")
    if not filename:
        missing.append("<missing filename>")
        continue
    full_path = os.path.join(icon_dir, filename)
    if not filename.lower().endswith(".png") or not os.path.isfile(full_path):
        missing.append(filename)

if missing:
    print(f"error: missing icon PNG(s): {', '.join(missing)}", file=sys.stderr)
    sys.exit(1)
PY
then
  record_pass "AppIcon.appiconset/Contents.json & PNGs"
else
  record_fail "AppIcon.appiconset/Contents.json & PNGs"
fi

# 5. App Store Connect screenshot dimensions
check_screenshots "docs/screenshots/macos" "2560" "1600"
check_screenshots "docs/screenshots/ios" "1320" "2868"
check_screenshots "docs/screenshots/ipad" "2048" "2732"

# 6. Temp-copy xcodegen generate & generated QuickLookExtension/Info.plist lint
if ! command -v xcodegen >/dev/null 2>&1; then
  record_fail "xcodegen not installed"
else
  work_copy="$PREFLIGHT_TMP/repo"
  mkdir -p "$work_copy"
  rsync -a --exclude='.git' --exclude='.build' --exclude='*.xcodeproj' "$ROOT/" "$work_copy/"
  if (cd "$work_copy" && nice -n 10 xcodegen generate >/dev/null 2>&1); then
    record_pass "xcodegen generate (temp copy)"
    if [[ -f "$work_copy/QuickLookExtension/Info.plist" ]] && plutil -lint "$work_copy/QuickLookExtension/Info.plist" >/dev/null 2>&1; then
      record_pass "plutil -lint QuickLookExtension/Info.plist (generated)"
    else
      record_fail "plutil -lint QuickLookExtension/Info.plist (generated)"
    fi
  else
    record_fail "xcodegen generate (temp copy)"
  fi
fi

echo ""
echo "Release preflight summary: $passed passed, $failed failed"
if (( failed > 0 )); then
  exit 1
fi
