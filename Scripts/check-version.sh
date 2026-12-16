#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_YML="$ROOT/project.yml"
INFO_PLIST="$ROOT/App/Info.plist"

yml_version="$(sed -nE 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"([^"]+)".*/\1/p' "$PROJECT_YML" | head -n1)"
plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST")"

if [[ -z "$yml_version" || -z "$plist_version" ]]; then
  echo "error: failed to read MARKETING_VERSION ($yml_version) or CFBundleShortVersionString ($plist_version)" >&2
  exit 1
fi

if [[ "$yml_version" != "$plist_version" ]]; then
  echo "error: version mismatch: project.yml=$yml_version vs App/Info.plist=$plist_version" >&2
  exit 1
fi

if [[ ! "$yml_version" =~ ^0\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: version '$yml_version' violates pre-1.0 SemVer policy (must match 0.MINOR.PATCH, never >= 1.0.0)" >&2
  exit 1
fi

echo "ok: SemVer pre-1.0 check passed ($yml_version)"
