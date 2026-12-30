"""Unit tests for Scripts/validate_store_metadata.py."""
from __future__ import annotations

import importlib.util
import json
import plistlib
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "Scripts/validate_store_metadata.py"

spec = importlib.util.spec_from_file_location("validate_store_metadata", SCRIPT)
assert spec and spec.loader
validator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)


def _write_valid_fixture(root: Path) -> None:
    (root / "fastlane/metadata/en-US/review_information").mkdir(parents=True)
    (root / "fastlane/Appfile").write_text(
        'app_identifier("com.andrewbierman.shale")\nteam_id("666HGMV2LU")\n',
        encoding="utf-8",
    )
    (root / "fastlane/Deliverfile").write_text(
        'app_identifier("com.andrewbierman.shale")\n'
        'metadata_path("./fastlane/metadata")\n'
        "add_id_info_uses_idfa: false\n"
        "export_compliance_uses_encryption: false\n",
        encoding="utf-8",
    )
    files = {
        "name.txt": "Shale Markdown",
        "subtitle.txt": "Fast Native Markdown Editor",
        "description.txt": "Native Markdown viewer and editor for Apple devices.",
        "keywords.txt": "markdown,editor,preview,notes",
        "promotional_text.txt": "Fast native Markdown for Mac, iPad, and iPhone.",
        "release_notes.txt": "Bug fixes and performance improvements.",
        "privacy_url.txt": "https://biermancollective.com/privacy-policy",
        "support_url.txt": "https://github.com/andrew-bierman/shale/issues",
        "marketing_url.txt": "https://biermancollective.com",
        "copyright.txt": "© 2026 Bierman Collective LLC",
        "primary_category.txt": "PRODUCTIVITY",
        "review_information/notes.txt": "Local Markdown editor, no account required.",
    }
    for rel, content in files.items():
        (root / "fastlane/metadata/en-US" / rel).write_text(content + "\n", encoding="utf-8")

    (root / ".github").mkdir()
    (root / ".github/asc-submit.json").write_text(
        json.dumps({"primary_category": "PRODUCTIVITY"}),
        encoding="utf-8",
    )

    (root / "App").mkdir()
    (root / "App/PrivacyInfo.xcprivacy").write_bytes(
        plistlib.dumps({
            "NSPrivacyTracking": False,
            "NSPrivacyTrackingDomains": [],
            "NSPrivacyCollectedDataTypes": [],
            "NSPrivacyAccessedAPITypes": [
                {
                    "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
                    "NSPrivacyAccessedAPITypeReasons": ["CA92.1"],
                },
                {
                    "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryFileTimestamp",
                    "NSPrivacyAccessedAPITypeReasons": ["C617.1"],
                },
            ],
        })
    )
    (root / "QuickLookExtension").mkdir()
    (root / "QuickLookExtension/PrivacyInfo.xcprivacy").write_bytes(
        plistlib.dumps({
            "NSPrivacyTracking": False,
            "NSPrivacyTrackingDomains": [],
            "NSPrivacyCollectedDataTypes": [],
            "NSPrivacyAccessedAPITypes": [],
        })
    )


class ValidateStoreMetadataTests(unittest.TestCase):
    def test_repo_passes_validation(self) -> None:
        self.assertEqual(validator.validate_all(ROOT), [])

    def test_character_limits_enforced(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_valid_fixture(root)
            meta = root / "fastlane/metadata/en-US"
            (meta / "name.txt").write_text("X" * 31, encoding="utf-8")
            (meta / "subtitle.txt").write_text("Y" * 31, encoding="utf-8")
            (meta / "promotional_text.txt").write_text("Z" * 171, encoding="utf-8")
            (meta / "keywords.txt").write_text("a" * 101, encoding="utf-8")
            (meta / "description.txt").write_text("D" * 4001, encoding="utf-8")
            problems = validator.validate_metadata_files(root)
            self.assertTrue(any("name.txt" in p and "30" in p for p in problems), problems)
            self.assertTrue(any("subtitle.txt" in p and "30" in p for p in problems), problems)
            self.assertTrue(any("promotional_text.txt" in p and "170" in p for p in problems), problems)
            self.assertTrue(any("keywords.txt" in p and "100" in p for p in problems), problems)
            self.assertTrue(any("description.txt" in p and "4000" in p for p in problems), problems)

    def test_keyword_hygiene_and_placeholders_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_valid_fixture(root)
            meta = root / "fastlane/metadata/en-US"
            (meta / "keywords.txt").write_text("markdown, editor,markdown,,notes", encoding="utf-8")
            (meta / "release_notes.txt").write_text("TODO add release notes", encoding="utf-8")
            problems = validator.validate_metadata_files(root)
            self.assertTrue(any("extra whitespace" in p for p in problems), problems)
            self.assertTrue(any("duplicate keyword" in p for p in problems), problems)
            self.assertTrue(any("empty keyword" in p for p in problems), problems)
            self.assertTrue(any("placeholder text" in p for p in problems), problems)

    def test_canonical_urls_and_category_mismatch_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_valid_fixture(root)
            meta = root / "fastlane/metadata/en-US"
            (meta / "privacy_url.txt").write_text("https://wrong.invalid/privacy", encoding="utf-8")
            (meta / "support_url.txt").write_text("http://github.com/andrew-bierman/shale/issues", encoding="utf-8")
            (meta / "marketing_url.txt").write_text("http://biermancollective.com", encoding="utf-8")
            (meta / "primary_category.txt").write_text("UTILITIES", encoding="utf-8")
            problems = validator.validate_metadata_files(root)
            self.assertTrue(any("privacy_url.txt" in p for p in problems), problems)
            self.assertTrue(any("support_url.txt" in p for p in problems), problems)
            self.assertTrue(any("marketing_url.txt" in p for p in problems), problems)
            self.assertTrue(any("does not match" in p for p in problems), problems)

    def test_missing_privacy_reasons_and_tracking_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_valid_fixture(root)
            (root / "App/PrivacyInfo.xcprivacy").write_bytes(
                plistlib.dumps({
                    "NSPrivacyTracking": True,
                    "NSPrivacyTrackingDomains": ["tracker.example"],
                    "NSPrivacyCollectedDataTypes": [],
                    "NSPrivacyAccessedAPITypes": [
                        {
                            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
                            "NSPrivacyAccessedAPITypeReasons": ["BAD.1"],
                        }
                    ],
                })
            )
            problems = validator.validate_privacy_manifests(root)
            self.assertTrue(any("NSPrivacyTracking must be false" in p for p in problems), problems)
            self.assertTrue(any("NSPrivacyTrackingDomains" in p for p in problems), problems)
            self.assertTrue(any("invalid reason" in p for p in problems), problems)
            self.assertTrue(any("CA92.1" in p for p in problems), problems)
            self.assertTrue(any("C617.1" in p for p in problems), problems)

    def test_fastlane_config_mismatches_caught(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_valid_fixture(root)
            (root / "fastlane/Appfile").write_text('app_identifier("com.other.app")\n', encoding="utf-8")
            problems = validator.validate_fastlane_config(root)
            self.assertTrue(any("app_identifier" in p for p in problems), problems)
            self.assertTrue(any("team_id" in p for p in problems), problems)


if __name__ == "__main__":
    unittest.main()
