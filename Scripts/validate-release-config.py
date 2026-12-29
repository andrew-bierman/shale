#!/usr/bin/env python3
"""Validate Shale App Store Connect config, AppIcon catalog, and ExportOptions plist."""
from __future__ import annotations

import json
import plistlib
import re
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def png_info(path: Path) -> tuple[int, int, int]:
    """Return (width, height, color_type) from a PNG IHDR chunk without external dependencies.

    Validates the full IHDR framing (length field, CRC, non-zero dimensions)
    so a truncated or hand-edited header cannot pass as a real icon.
    """
    data = path.read_bytes()
    if len(data) < 33 or data[:8] != PNG_SIGNATURE or data[12:16] != b"IHDR":
        raise ValueError(f"Not a valid PNG file: {path}")
    if struct.unpack(">I", data[8:12])[0] != 13:
        raise ValueError(f"Invalid PNG IHDR length in {path}")
    width, height, _bit_depth, color_type = struct.unpack(">IIBB", data[16:26])
    if width == 0 or height == 0:
        raise ValueError(f"PNG has zero dimensions in {path}")
    stored_crc = struct.unpack(">I", data[29:33])[0]
    if zlib.crc32(data[12:29]) & 0xFFFFFFFF != stored_crc:
        raise ValueError(f"PNG IHDR CRC mismatch in {path}")
    return width, height, color_type


def validate_asc_submit(root: Path) -> list[str]:
    problems: list[str] = []
    asc_path = root / ".github/asc-submit.json"
    if not asc_path.is_file():
        return ["Missing .github/asc-submit.json"]
    try:
        asc = json.loads(asc_path.read_text(encoding="utf-8"))
    except ValueError as err:
        return [f"Invalid JSON in .github/asc-submit.json: {err}"]
    if not isinstance(asc, dict):
        return [f"asc-submit.json: top level must be a JSON object, got {type(asc).__name__}"]

    bundle_id = asc.get("bundle_id")
    if not isinstance(bundle_id, str) or not bundle_id.strip():
        problems.append("asc-submit.json: missing bundle_id")
    else:
        project_yml = root / "project.yml"
        if not project_yml.is_file():
            problems.append("asc-submit.json: project.yml not found (cannot verify bundle_id)")
        elif f"PRODUCT_BUNDLE_IDENTIFIER: {bundle_id.strip()}" not in project_yml.read_text(encoding="utf-8"):
            problems.append(f"asc-submit.json: bundle_id {bundle_id!r} not found in project.yml")

    metadata_doc = asc.get("metadata_doc")
    if metadata_doc is not None:
        if not isinstance(metadata_doc, str) or not metadata_doc.strip():
            problems.append("asc-submit.json: metadata_doc must be a non-empty string")
        elif not (root / metadata_doc).is_file():
            problems.append(f"asc-submit.json: metadata_doc not found: {metadata_doc}")

    age_rating = asc.get("age_rating")
    if age_rating is None:
        problems.append("asc-submit.json: missing age_rating.preset")
    elif not isinstance(age_rating, dict):
        problems.append("asc-submit.json: age_rating must be an object with a preset")
    elif not str(age_rating.get("preset") or "").strip():
        problems.append("asc-submit.json: missing age_rating.preset")

    platforms = asc.get("platforms")
    if not isinstance(platforms, dict):
        problems.append("asc-submit.json: platforms must be an object")
    else:
        for platform in ("ios", "macos"):
            if platform not in platforms:
                problems.append(f"asc-submit.json: missing platform {platform!r}")

    return problems


def validate_app_icons(root: Path) -> list[str]:
    problems: list[str] = []
    iconset = root / "App/Assets.xcassets/AppIcon.appiconset"
    contents_path = iconset / "Contents.json"
    if not contents_path.is_file():
        return ["Missing App/Assets.xcassets/AppIcon.appiconset/Contents.json"]
    try:
        contents = json.loads(contents_path.read_text(encoding="utf-8"))
    except ValueError as err:
        return [f"Invalid JSON in AppIcon Contents.json: {err}"]
    if not isinstance(contents, dict):
        return [f"AppIcon Contents.json: top level must be a JSON object, got {type(contents).__name__}"]

    images = contents.get("images")
    if not isinstance(images, list):
        return ["AppIcon Contents.json: images must be a list"]
    if not images:
        return ["AppIcon Contents.json has no image entries"]

    referenced: set[str] = set()
    for entry in images:
        if not isinstance(entry, dict):
            problems.append(f"AppIcon entry must be an object: {entry}")
            continue
        filename = entry.get("filename")
        if not isinstance(filename, str) or not filename:
            problems.append(f"AppIcon entry missing filename: {entry}")
            continue
        referenced.add(filename)
        png_path = iconset / filename
        if not png_path.is_file():
            problems.append(f"AppIcon missing file: {filename}")
            continue

        match = re.fullmatch(r"(\d+)x(\d+)", str(entry.get("size") or ""))
        scale_match = re.fullmatch(r"(\d+)x", str(entry.get("scale") or "1x"))
        if not match or not scale_match or int(match.group(1)) == 0 or int(match.group(2)) == 0:
            problems.append(f"AppIcon invalid size/scale for {filename}: {entry.get('size')} @ {entry.get('scale')}")
            continue

        scale = int(scale_match.group(1))
        if scale == 0:
            problems.append(f"AppIcon invalid size/scale for {filename}: {entry.get('size')} @ {entry.get('scale')}")
            continue
        expected = (int(match.group(1)) * scale, int(match.group(2)) * scale)
        try:
            width, height, color_type = png_info(png_path)
        except ValueError as err:
            problems.append(str(err))
            continue

        if (width, height) != expected:
            problems.append(f"AppIcon {filename}: dimensions {(width, height)} do not match expected {expected}")

        if entry.get("platform") == "ios" and color_type in (4, 6):
            problems.append(
                f"AppIcon {filename}: iOS icon must be opaque (no alpha channel), got PNG color_type={color_type}"
            )

    for png in sorted(iconset.glob("*.png")):
        if png.name not in referenced:
            problems.append(f"AppIcon unreferenced PNG file: {png.name}")

    return problems


def validate_export_options(root: Path) -> list[str]:
    export_plist = root / "App/ExportOptions-AppStore.plist"
    if not export_plist.is_file():
        return ["Missing App/ExportOptions-AppStore.plist"]
    try:
        plist = plistlib.loads(export_plist.read_bytes())
    except Exception as err:  # noqa: BLE001
        return [f"Invalid plist in App/ExportOptions-AppStore.plist: {err}"]
    if not isinstance(plist, dict):
        return [f"App/ExportOptions-AppStore.plist: top level must be a dict, got {type(plist).__name__}"]
    if plist.get("method") != "app-store-connect":
        return [f"App/ExportOptions-AppStore.plist: expected method 'app-store-connect', got {plist.get('method')!r}"]
    return []


def validate_all(root: Path = ROOT) -> list[str]:
    return validate_asc_submit(root) + validate_app_icons(root) + validate_export_options(root)


def main() -> int:
    problems = validate_all(ROOT)
    if problems:
        for problem in problems:
            print(f"ERROR: {problem}", file=sys.stderr)
        return 1
    print("OK: Shale ASC config, AppIcon catalog, and ExportOptions-AppStore.plist are valid.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
