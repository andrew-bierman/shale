#!/usr/bin/env bash
# Reads changed paths on stdin, one per line. Prints "true" when one of them can change whether
# the app, the Quick Look extension or their test targets compile, and "false" otherwise.
set -euo pipefail

while IFS= read -r path || [[ -n "$path" ]]; do
  case "$path" in
    # Sources/ counts: a ShaleCore API change can break App/, which `swift test` never compiles.
    App/* | QuickLookExtension/* | UITests/* | Tests/QuickLookTests/* | Sources/* | \
      project.yml | Package.swift | Package.resolved | \
      .github/workflows/ci.yml | Scripts/needs-app-build.sh)
      echo true
      exit 0
      ;;
  esac
done
echo false
