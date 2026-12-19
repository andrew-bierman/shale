#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck "$ROOT"/Scripts/*.sh
  echo "ok: shellcheck passed for Scripts/*.sh"
else
  echo "warn: shellcheck not installed; skipping shellcheck"
fi

PYTHON_BIN="$(command -v python3 || true)"
if [[ -z "$PYTHON_BIN" || "$PYTHON_BIN" == "/usr/bin/python3" ]]; then
  if [[ -d "/Library/Developer/CommandLineTools" ]] && ! /usr/bin/python3 --version >/dev/null 2>&1; then
    export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
  fi
  PYTHON_BIN="/usr/bin/python3"
fi

"$PYTHON_BIN" - "$ROOT" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1]).resolve()

# 1. Pure-native & sandbox invariants
forbidden_patterns = [
    b"WKWebView",
    b"import WebKit",
    b"com.apple.security.network",
]
scan_dirs = ["App", "Sources", "QuickLookExtension"]
violations = []

for rel_dir in scan_dirs:
    base = root / rel_dir
    if not base.is_dir():
        violations.append(f"missing expected directory: {rel_dir}")
        continue
    for path in sorted(base.rglob("*")):
        if not path.is_file():
            continue
        data = path.read_bytes()
        for pat in forbidden_patterns:
            if pat in data:
                rel_path = path.relative_to(root)
                violations.append(f"forbidden pattern {pat.decode('ascii')} found in {rel_path}")

if violations:
    for v in violations:
        print(f"error: {v}", file=sys.stderr)
    sys.exit(1)

print("ok: pure-native & sandbox invariants verified (no WKWebView, import WebKit, or com.apple.security.network)")

# 2. Relative Markdown file link verification
md_files = []
for name in ("README.md", "CONTRIBUTING.md", "SECURITY.md"):
    candidate = root / name
    if candidate.is_file():
        md_files.append(candidate)

docs_dir = root / "docs"
if docs_dir.is_dir():
    md_files.extend(sorted(docs_dir.glob("*.md")))

link_re = re.compile(r"!?\[[^\]]*\]\(([^)]+)\)")
broken_links = []

for md_file in md_files:
    text = md_file.read_text(encoding="utf-8")
    in_fence = False
    for line_no, line in enumerate(text.splitlines(), start=1):
        stripped = line.lstrip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue

        for match in link_re.finditer(line):
            raw_target = match.group(1).strip()
            if not raw_target:
                continue
            if raw_target.startswith("<") and raw_target.endswith(">"):
                raw_target = raw_target[1:-1].strip()
            else:
                # Strip optional Markdown link title: path "title"
                raw_target = raw_target.split()[0]

            if (
                raw_target.startswith("http://")
                or raw_target.startswith("https://")
                or raw_target.startswith("mailto:")
                or raw_target.startswith("#")
            ):
                continue

            target_path_str = raw_target.split("#", 1)[0].split("?", 1)[0]
            if not target_path_str:
                continue

            if target_path_str.startswith("/"):
                resolved = (root / target_path_str.lstrip("/")).resolve()
            else:
                resolved = (md_file.parent / target_path_str).resolve()

            if not resolved.exists():
                rel_md = md_file.relative_to(root)
                broken_links.append(f"{rel_md}:{line_no}: broken relative link '{raw_target}'")

if broken_links:
    for err in broken_links:
        print(f"error: {err}", file=sys.stderr)
    sys.exit(1)

print(f"ok: all relative Markdown links resolved across {len(md_files)} file(s)")
PY

"$ROOT/Scripts/release-preflight.sh"
