#!/usr/bin/env python3
"""Validate Shale fastlane App Store metadata, Deliver config, and PrivacyInfo.xcprivacy manifests."""
from __future__ import annotations

import json
import plistlib
import re
import sys
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[1]

EXPECTED_BUNDLE_ID = "com.andrewbierman.shale"
EXPECTED_TEAM_ID = "666HGMV2LU"
EXPECTED_PRIVACY_URL = "https://biermancollective.com/privacy-policy"
EXPECTED_SUPPORT_URL = "https://github.com/andrew-bierman/shale/issues"

CHAR_LIMITS: dict[str, int] = {
    "name.txt": 30,
    "subtitle.txt": 30,
    "promotional_text.txt": 170,
    "keywords.txt": 100,
    "description.txt": 4000,
    "release_notes.txt": 4000,
    "review_information/notes.txt": 4000,
}

REQUIRED_METADATA_FILES: tuple[str, ...] = (
    "name.txt",
    "subtitle.txt",
    "description.txt",
    "keywords.txt",
    "promotional_text.txt",
    "release_notes.txt",
    "privacy_url.txt",
    "support_url.txt",
    "marketing_url.txt",
    "copyright.txt",
    "primary_category.txt",
    "review_information/notes.txt",
)

VALID_CATEGORIES: frozenset[str] = frozenset({
    "BOOKS",
    "BUSINESS",
    "DEVELOPER_TOOLS",
    "EDUCATION",
    "ENTERTAINMENT",
    "FINANCE",
    "FOOD_AND_DRINK",
    "GAMES",
    "GRAPHICS_AND_DESIGN",
    "HEALTH_AND_FITNESS",
    "LIFESTYLE",
    "MAGAZINES_AND_NEWSPAPERS",
    "MEDICAL",
    "MUSIC",
    "NAVIGATION",
    "NEWS",
    "PHOTO_AND_VIDEO",
    "PRODUCTIVITY",
    "REFERENCE",
    "SHOPPING",
    "SOCIAL_NETWORKING",
    "SPORTS",
    "TRAVEL",
    "UTILITIES",
    "WEATHER",
})

ALLOWED_API_REASONS: dict[str, frozenset[str]] = {
    "NSPrivacyAccessedAPICategoryFileTimestamp": frozenset({"DDA9.1", "C617.1", "3B52.1", "0A2A.1"}),
    "NSPrivacyAccessedAPICategorySystemBootTime": frozenset({"35F9.1", "8FFB.1", "3D61.1"}),
    "NSPrivacyAccessedAPICategoryDiskSpace": frozenset({"85F4.1", "E174.1", "7D9E.1", "B728.1"}),
    "NSPrivacyAccessedAPICategoryActiveKeyboards": frozenset({"3EC4.1", "54BD.1"}),
    "NSPrivacyAccessedAPICategoryUserDefaults": frozenset({"CA92.1", "1C8F.1", "C56D.1", "AC6B.1"}),
}

PLACEHOLDER_RE = re.compile(r"\b(TODO|TBD|FIXME|XXX)\b|example\.com", re.IGNORECASE)


def _is_valid_https_url(value: str) -> bool:
    parsed = urlparse(value)
    return parsed.scheme == "https" and bool(parsed.netloc) and " " not in value


def validate_fastlane_config(root: Path) -> list[str]:
    problems: list[str] = []
    appfile = root / "fastlane/Appfile"
    deliverfile = root / "fastlane/Deliverfile"

    if not appfile.is_file():
        problems.append("Missing fastlane/Appfile")
    else:
        text = appfile.read_text(encoding="utf-8")
        if f'app_identifier("{EXPECTED_BUNDLE_ID}")' not in text:
            problems.append(f"fastlane/Appfile: expected app_identifier({EXPECTED_BUNDLE_ID!r})")
        if f'team_id("{EXPECTED_TEAM_ID}")' not in text:
            problems.append(f"fastlane/Appfile: expected team_id({EXPECTED_TEAM_ID!r})")

    if not deliverfile.is_file():
        problems.append("Missing fastlane/Deliverfile")
    else:
        text = deliverfile.read_text(encoding="utf-8")
        if f'app_identifier("{EXPECTED_BUNDLE_ID}")' not in text:
            problems.append(f"fastlane/Deliverfile: expected app_identifier({EXPECTED_BUNDLE_ID!r})")
        if 'metadata_path("./fastlane/metadata")' not in text:
            problems.append('fastlane/Deliverfile: expected metadata_path("./fastlane/metadata")')
        if "export_compliance_uses_encryption: false" not in text:
            problems.append("fastlane/Deliverfile: expected export_compliance_uses_encryption: false")
        if "add_id_info_uses_idfa: false" not in text:
            problems.append("fastlane/Deliverfile: expected add_id_info_uses_idfa: false")

    return problems


def validate_metadata_files(root: Path, locale: str = "en-US") -> list[str]:
    problems: list[str] = []
    meta_dir = root / "fastlane/metadata" / locale
    if not meta_dir.is_dir():
        return [f"Missing metadata directory: fastlane/metadata/{locale}"]

    values: dict[str, str] = {}
    for rel in REQUIRED_METADATA_FILES:
        path = meta_dir / rel
        if not path.is_file():
            problems.append(f"Missing fastlane/metadata/{locale}/{rel}")
            continue
        raw = path.read_text(encoding="utf-8").strip()
        if not raw:
            problems.append(f"fastlane/metadata/{locale}/{rel}: file must not be empty")
            continue
        values[rel] = raw

        if PLACEHOLDER_RE.search(raw):
            problems.append(f"fastlane/metadata/{locale}/{rel}: contains placeholder text")

        limit = CHAR_LIMITS.get(rel)
        if limit is not None and len(raw) > limit:
            problems.append(
                f"fastlane/metadata/{locale}/{rel}: length {len(raw)} exceeds App Store limit of {limit} chars"
            )

    if "keywords.txt" in values:
        kw_raw = values["keywords.txt"]
        if "\n" in kw_raw:
            problems.append(f"fastlane/metadata/{locale}/keywords.txt: must be a single comma-separated line")
        tokens = kw_raw.split(",")
        seen: set[str] = set()
        for token in tokens:
            if not token or not token.strip():
                problems.append(f"fastlane/metadata/{locale}/keywords.txt: contains empty keyword entry")
                continue
            if token != token.strip():
                problems.append(
                    f"fastlane/metadata/{locale}/keywords.txt: extra whitespace around comma in {token!r}"
                )
            folded = token.strip().casefold()
            if folded in seen:
                problems.append(f"fastlane/metadata/{locale}/keywords.txt: duplicate keyword {token.strip()!r}")
            seen.add(folded)

    if "privacy_url.txt" in values:
        if values["privacy_url.txt"] != EXPECTED_PRIVACY_URL:
            problems.append(
                f"fastlane/metadata/{locale}/privacy_url.txt: expected {EXPECTED_PRIVACY_URL!r}, "
                f"got {values['privacy_url.txt']!r}"
            )

    if "support_url.txt" in values:
        if values["support_url.txt"] != EXPECTED_SUPPORT_URL:
            problems.append(
                f"fastlane/metadata/{locale}/support_url.txt: expected {EXPECTED_SUPPORT_URL!r}, "
                f"got {values['support_url.txt']!r}"
            )

    if "marketing_url.txt" in values and not _is_valid_https_url(values["marketing_url.txt"]):
        problems.append(
            f"fastlane/metadata/{locale}/marketing_url.txt: invalid HTTPS URL {values['marketing_url.txt']!r}"
        )

    if "copyright.txt" in values and not re.search(r"\b20\d{2}\b", values["copyright.txt"]):
        problems.append(f"fastlane/metadata/{locale}/copyright.txt: must include a 4-digit year")

    if "primary_category.txt" in values:
        cat = values["primary_category.txt"]
        if cat not in VALID_CATEGORIES:
            problems.append(f"fastlane/metadata/{locale}/primary_category.txt: invalid ASC category {cat!r}")
        asc_path = root / ".github/asc-submit.json"
        if asc_path.is_file():
            try:
                asc = json.loads(asc_path.read_text(encoding="utf-8"))
                expected_cat = asc.get("primary_category") if isinstance(asc, dict) else None
                if isinstance(expected_cat, str) and expected_cat and cat != expected_cat:
                    problems.append(
                        f"fastlane/metadata/{locale}/primary_category.txt: {cat!r} does not match "
                        f".github/asc-submit.json primary_category {expected_cat!r}"
                    )
            except ValueError:
                pass

    return problems


def validate_privacy_manifest(
    path: Path,
    *,
    label: str,
    required_reasons: dict[str, set[str]],
) -> list[str]:
    problems: list[str] = []
    if not path.is_file():
        return [f"Missing privacy manifest: {label}"]

    try:
        plist = plistlib.loads(path.read_bytes())
    except Exception as err:  # noqa: BLE001
        return [f"{label}: invalid plist ({err})"]

    if not isinstance(plist, dict):
        return [f"{label}: top-level plist object must be a dictionary"]

    if plist.get("NSPrivacyTracking") is not False:
        problems.append(f"{label}: NSPrivacyTracking must be false")
    if plist.get("NSPrivacyTrackingDomains") != []:
        problems.append(f"{label}: NSPrivacyTrackingDomains must be an empty array")
    if plist.get("NSPrivacyCollectedDataTypes") != []:
        problems.append(f"{label}: NSPrivacyCollectedDataTypes must be an empty array (Data Not Collected)")

    api_types = plist.get("NSPrivacyAccessedAPITypes")
    if not isinstance(api_types, list):
        problems.append(f"{label}: NSPrivacyAccessedAPITypes must be an array")
        return problems

    declared: dict[str, set[str]] = {}
    for index, entry in enumerate(api_types):
        if not isinstance(entry, dict):
            problems.append(f"{label}: NSPrivacyAccessedAPITypes[{index}] must be a dict")
            continue
        category = entry.get("NSPrivacyAccessedAPIType")
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons")
        if not isinstance(category, str) or category not in ALLOWED_API_REASONS:
            problems.append(f"{label}: unknown NSPrivacyAccessedAPIType {category!r}")
            continue
        if not isinstance(reasons, list) or not reasons:
            problems.append(f"{label}: {category} must declare at least one reason")
            continue
        allowed = ALLOWED_API_REASONS[category]
        for reason in reasons:
            if not isinstance(reason, str) or reason not in allowed:
                problems.append(f"{label}: invalid reason {reason!r} for {category}")
            else:
                declared.setdefault(category, set()).add(reason)

    for req_cat, req_codes in required_reasons.items():
        actual = declared.get(req_cat, set())
        missing = sorted(req_codes - actual)
        if missing:
            problems.append(f"{label}: missing required reason(s) {missing} for {req_cat}")

    return problems


def validate_privacy_manifests(root: Path) -> list[str]:
    problems = validate_privacy_manifest(
        root / "App/PrivacyInfo.xcprivacy",
        label="App/PrivacyInfo.xcprivacy",
        required_reasons={
            "NSPrivacyAccessedAPICategoryUserDefaults": {"CA92.1"},
            "NSPrivacyAccessedAPICategoryFileTimestamp": {"C617.1"},
        },
    )
    problems += validate_privacy_manifest(
        root / "QuickLookExtension/PrivacyInfo.xcprivacy",
        label="QuickLookExtension/PrivacyInfo.xcprivacy",
        required_reasons={},
    )
    return problems


def validate_all(root: Path = ROOT) -> list[str]:
    return (
        validate_fastlane_config(root)
        + validate_metadata_files(root)
        + validate_privacy_manifests(root)
    )


def main() -> int:
    problems = validate_all(ROOT)
    if problems:
        for problem in problems:
            print(f"ERROR: {problem}", file=sys.stderr)
        return 1
    print("OK: Shale fastlane metadata, Deliver config, and PrivacyInfo.xcprivacy manifests are valid.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
