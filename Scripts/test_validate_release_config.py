"""Unit tests for Scripts/validate-release-config.py."""
from __future__ import annotations

import importlib.util
import json
import plistlib
import struct
import tempfile
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "Scripts/validate-release-config.py"

spec = importlib.util.spec_from_file_location("validate_release_config", SCRIPT)
assert spec and spec.loader
validator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)


def make_png(width: int, height: int, color_type: int) -> bytes:
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    ihdr_chunk = (
        struct.pack(">I", len(ihdr))
        + b"IHDR"
        + ihdr
        + struct.pack(">I", zlib.crc32(b"IHDR" + ihdr) & 0xFFFFFFFF)
    )
    iend_chunk = struct.pack(">I", 0) + b"IEND" + struct.pack(">I", zlib.crc32(b"IEND") & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + ihdr_chunk + iend_chunk


class ValidateReleaseConfigTests(unittest.TestCase):
    def test_repo_passes_validation(self) -> None:
        self.assertEqual(validator.validate_all(ROOT), [])

    def test_bundle_id_mismatch_and_missing_fields_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github").mkdir()
            (root / "project.yml").write_text("PRODUCT_BUNDLE_IDENTIFIER: com.example.other\n", encoding="utf-8")
            asc = {
                "bundle_id": "com.andrewbierman.shale",
                "metadata_doc": "docs/missing.md",
                "platforms": {"ios": {}},
            }
            (root / ".github/asc-submit.json").write_text(json.dumps(asc), encoding="utf-8")
            problems = validator.validate_asc_submit(root)
            self.assertTrue(any("not found in project.yml" in p for p in problems), problems)
            self.assertTrue(any("metadata_doc not found" in p for p in problems), problems)
            self.assertTrue(any("missing age_rating.preset" in p for p in problems), problems)
            self.assertTrue(any("missing platform 'macos'" in p for p in problems), problems)

    def test_ios_alpha_icon_and_orphan_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            iconset = root / "App/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            (iconset / "AppIcon-ios-1024.png").write_bytes(make_png(512, 512, color_type=6))
            (iconset / "Orphan.png").write_bytes(make_png(1024, 1024, color_type=2))
            contents = {
                "images": [
                    {
                        "filename": "AppIcon-ios-1024.png",
                        "idiom": "universal",
                        "platform": "ios",
                        "size": "1024x1024",
                    }
                ],
                "info": {"author": "xcode", "version": 1},
            }
            (iconset / "Contents.json").write_text(json.dumps(contents), encoding="utf-8")
            problems = validator.validate_app_icons(root)
            self.assertTrue(any("dimensions (512, 512)" in p for p in problems), problems)
            self.assertTrue(any("must be opaque" in p for p in problems), problems)
            self.assertTrue(any("unreferenced PNG file: Orphan.png" in p for p in problems), problems)

    def test_bad_export_plist_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "App").mkdir()
            (root / "App/ExportOptions-AppStore.plist").write_bytes(plistlib.dumps({"method": "development"}))
            problems = validator.validate_export_options(root)
            self.assertTrue(any("app-store-connect" in p for p in problems), problems)

    def test_non_object_json_and_plist_report_problems_not_crashes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github").mkdir()
            (root / ".github/asc-submit.json").write_text(json.dumps(["ios"]), encoding="utf-8")
            self.assertTrue(any("top level" in p for p in validator.validate_asc_submit(root)))

            iconset = root / "App/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            (iconset / "Contents.json").write_text(json.dumps(["x.png"]), encoding="utf-8")
            self.assertTrue(any("top level" in p for p in validator.validate_app_icons(root)))

            (root / "App").mkdir(exist_ok=True)
            (root / "App/ExportOptions-AppStore.plist").write_bytes(plistlib.dumps(["app-store-connect"]))
            self.assertTrue(any("top level" in p for p in validator.validate_export_options(root)))

    def test_wrong_typed_asc_fields_report_problems_not_crashes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github").mkdir()
            # No project.yml: bundle check must be reported, not silently skipped.
            asc = {
                "bundle_id": 42,
                "metadata_doc": 42,
                "age_rating": "4+",
                "platforms": ["ios", "macos"],
            }
            (root / ".github/asc-submit.json").write_text(json.dumps(asc), encoding="utf-8")
            problems = validator.validate_asc_submit(root)
            self.assertTrue(any("missing bundle_id" in p for p in problems), problems)
            self.assertTrue(any("metadata_doc must be" in p for p in problems), problems)
            self.assertTrue(any("age_rating must be" in p for p in problems), problems)
            self.assertTrue(any("platforms must be" in p for p in problems), problems)

    def test_missing_project_yml_is_reported(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / ".github").mkdir()
            asc = {
                "bundle_id": "com.example.shale",
                "age_rating": {"preset": "4+"},
                "platforms": {"ios": {}, "macos": {}},
            }
            (root / ".github/asc-submit.json").write_text(json.dumps(asc), encoding="utf-8")
            problems = validator.validate_asc_submit(root)
            self.assertTrue(any("project.yml not found" in p for p in problems), problems)

    def test_malformed_icon_entries_and_png_headers_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            iconset = root / "App/Assets.xcassets/AppIcon.appiconset"
            iconset.mkdir(parents=True)
            good = make_png(1024, 1024, color_type=2)
            (iconset / "Good.png").write_bytes(good)
            # Corrupt the IHDR CRC: dimensions still parse, but the header is not trustworthy.
            bad_crc = bytearray(good)
            bad_crc[29] ^= 0xFF
            (iconset / "BadCrc.png").write_bytes(bytes(bad_crc))
            (iconset / "Contents.json").write_text(
                json.dumps({
                    "images": [
                        "not-a-dict",
                        {"filename": "Good.png", "size": "1024x1024", "scale": "0x"},
                        {"filename": "BadCrc.png", "size": "1024x1024"},
                        {"filename": "Good.png", "size": "0x1024"},
                    ]
                }),
                encoding="utf-8",
            )
            problems = validator.validate_app_icons(root)
            self.assertTrue(any("must be an object" in p for p in problems), problems)
            self.assertTrue(any("scale" in p and "0x" in p for p in problems), problems)
            self.assertTrue(any("CRC mismatch" in p for p in problems), problems)
            self.assertTrue(any("invalid size/scale" in p for p in problems), problems)

    def test_png_info_rejects_truncated_and_zero_dimension_headers(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            truncated = root / "truncated.png"
            truncated.write_bytes(make_png(10, 10, color_type=2)[:20])
            with self.assertRaises(ValueError):
                validator.png_info(truncated)
            zero = root / "zero.png"
            zero.write_bytes(make_png(0, 10, color_type=2))
            with self.assertRaises(ValueError):
                validator.png_info(zero)


if __name__ == "__main__":
    unittest.main()
