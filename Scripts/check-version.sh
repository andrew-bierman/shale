#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_YML="$ROOT/project.yml"
INFO_PLIST="$ROOT/App/Info.plist"

extract_yml_values() {
  local key="$1"
  awk -v key="$key" '
    $0 ~ "^[[:space:]]*" key ":[[:space:]]*" {
      val = $0
      sub("^[[:space:]]*" key ":[[:space:]]*", "", val)
      sub(/[[:space:]]*(#.*)?$/, "", val)
      gsub(/^["'\'']|["'\'']$/, "", val)
      print val
    }
  ' "$PROJECT_YML"
}

check_version_group() {
  local label="$1"
  local regex="$2"
  local plist_key="$3"
  shift 3
  local yml_keys=("$@")

  local all_values=()
  local all_sources=()
  local key val count

  for key in "${yml_keys[@]}"; do
    count=0
    while IFS= read -r val; do
      count=$((count + 1))
      if [[ -z "$val" ]]; then
        echo "error: empty $key entry #$count in project.yml" >&2
        exit 1
      fi
      all_values+=("$val")
      all_sources+=("project.yml:$key#$count")
    done < <(extract_yml_values "$key")

    if (( count == 0 )); then
      echo "error: no $key entries found in project.yml" >&2
      exit 1
    fi
  done

  local plist_val
  plist_val="$(/usr/libexec/PlistBuddy -c "Print :$plist_key" "$INFO_PLIST" 2>/dev/null || true)"
  if [[ -z "$plist_val" ]]; then
    echo "error: failed to read $plist_key from App/Info.plist" >&2
    exit 1
  fi
  all_values+=("$plist_val")
  all_sources+=("App/Info.plist:$plist_key")

  local expected="${all_values[0]}"
  local i
  for ((i = 0; i < ${#all_values[@]}; i++)); do
    if [[ "${all_values[$i]}" != "$expected" ]]; then
      echo "error: $label mismatch: ${all_sources[0]}=$expected vs ${all_sources[$i]}=${all_values[$i]}" >&2
      exit 1
    fi
  done

  if [[ ! "$expected" =~ $regex ]]; then
    echo "error: $label '$expected' violates policy (must match $regex)" >&2
    exit 1
  fi

  echo "$expected"
}

marketing_version="$(check_version_group \
  "marketing version" \
  '^0\.[0-9]+\.[0-9]+$' \
  "CFBundleShortVersionString" \
  "MARKETING_VERSION" \
  "CFBundleShortVersionString")"

# The merge that raises `start` tags that number, so hold it to the same policy.
start="$(sed -nE 's/^  "start": "([^"]*)".*/\1/p' "$ROOT/.github/version.json")"
if [[ ! "$start" =~ ^0\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: start '$start' in .github/version.json must stay below 1.0.0 (0.MINOR.PATCH)" >&2
  exit 1
fi

build_version="$(check_version_group \
  "build version" \
  '^[1-9][0-9]*$' \
  "CFBundleVersion" \
  "CURRENT_PROJECT_VERSION" \
  "CFBundleVersion")"

echo "ok: version check passed (marketing=$marketing_version, build=$build_version)"
