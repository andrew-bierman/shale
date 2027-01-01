#!/usr/bin/env python3
"""Validate docs/config.schema.json against Sources/ShaleCore/ShaleConfig.swift
and test sample valid/invalid config payloads using only Python's standard library.
"""

from __future__ import annotations

import json
import math
import re
import sys
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parent.parent
SCHEMA_PATH = ROOT / "docs" / "config.schema.json"
SWIFT_PATH = ROOT / "Sources" / "ShaleCore" / "ShaleConfig.swift"

SWIFT_TO_JSON_TYPE = {
    "String": "string",
    "Bool": "boolean",
    "Double": "number",
}

PROP_TO_ALLOWED_CONST = {
    "defaultViewMode": "allowedDefaultViewModes",
    "toolbarModeStyle": "allowedToolbarModeStyles",
    "theme": "allowedThemes",
    "readingWidth": "allowedReadingWidths",
    "lineSpacing": "allowedLineSpacings",
    "previewStyle": "allowedPreviewStyles",
    "vibrancyMaterial": "allowedVibrancyMaterials",
    "externalReloadBehavior": "allowedExternalReloadBehaviors",
    "titleBarStyle": "allowedTitleBarStyles",
    "exportTheme": "allowedExportThemes",
    "launchBehavior": "allowedLaunchBehaviors",
    "showMarkdownSymbols": "allowedMarkdownSymbols",
}

PROP_TO_RANGE_CONST = {
    "fontSize": "fontSizeRange",
    "contentPadding": "contentPaddingRange",
    "windowTransparency": "windowTransparencyRange",
}


def parse_swift_config(swift_text: str) -> dict[str, Any]:
    # Extract enum raw values (e.g. TitleBarStyle.softBlur.rawValue)
    enum_cases: dict[str, dict[str, str]] = {}
    for enum_match in re.finditer(
        r"public enum (\w+):[^{]+\{(.*?)\n\}", swift_text, re.DOTALL
    ):
        enum_name, body = enum_match.groups()
        cases: dict[str, str] = {}
        for case_match in re.finditer(r'case\s+(\w+)\s*=\s*"([^"]+)"', body):
            cases[case_match.group(1)] = case_match.group(2)
        enum_cases[enum_name] = cases

    struct_match = re.search(
        r"public struct ShaleConfig:[^{]+\{(.*)", swift_text, re.DOTALL
    )
    if not struct_match:
        raise RuntimeError("Could not locate `public struct ShaleConfig` in Swift source")
    struct_body = struct_match.group(1)

    # Extract stored properties
    stored_props: dict[str, str] = {}
    for prop_match in re.finditer(
        r"^\s*public var (\w+):\s*(String|Bool|Double)\s*$",
        struct_body,
        re.MULTILINE,
    ):
        stored_props[prop_match.group(1)] = prop_match.group(2)

    # Extract static allowed string arrays
    allowed_arrays: dict[str, list[str]] = {}
    for arr_match in re.finditer(
        r"public static let (\w+):\s*\[String\]\s*=\s*\[(.*?)\]",
        struct_body,
        re.DOTALL,
    ):
        const_name, items_body = arr_match.groups()
        items = re.findall(r'"((?:[^"\\]|\\.)*)"', items_body)
        allowed_arrays[const_name] = items

    # Extract static ClosedRange<Double> bounds
    ranges: dict[str, tuple[float, float]] = {}
    for range_match in re.finditer(
        r"public static let (\w+):\s*ClosedRange<Double>\s*=\s*([0-9.]+)\.\.\.([0-9.]+)",
        struct_body,
    ):
        ranges[range_match.group(1)] = (
            float(range_match.group(2)),
            float(range_match.group(3)),
        )

    # Extract ShaleConfig memberwise init defaults
    init_match = re.search(
        r"public init\(\s*(defaultViewMode:.*?)\)\s*\{", struct_body, re.DOTALL
    )
    if not init_match:
        raise RuntimeError("Could not locate `public init(...)` in ShaleConfig")
    init_params = init_match.group(1)

    defaults: dict[str, Any] = {}
    for line in init_params.splitlines():
        line = line.strip().rstrip(",")
        if not line:
            continue
        m = re.match(r"(\w+):\s*(String|Bool|Double)\s*=\s*(.+)$", line)
        if not m:
            continue
        name, swift_type, raw_default = m.groups()
        raw_default = raw_default.strip()
        if swift_type == "Bool":
            defaults[name] = raw_default == "true"
        elif swift_type == "Double":
            defaults[name] = float(raw_default)
        elif swift_type == "String":
            if raw_default.startswith('"') and raw_default.endswith('"'):
                defaults[name] = raw_default[1:-1]
            else:
                enum_ref = re.match(r"(\w+)\.(\w+)\.rawValue", raw_default)
                if not enum_ref:
                    raise RuntimeError(f"Unsupported string default expression: {raw_default}")
                enum_name, case_name = enum_ref.groups()
                defaults[name] = enum_cases[enum_name][case_name]

    return {
        "stored_props": stored_props,
        "allowed_arrays": allowed_arrays,
        "ranges": ranges,
        "defaults": defaults,
    }


def validate_payload_against_schema(payload: Any, schema: dict[str, Any]) -> list[str]:
    errors: list[str] = []
    if not isinstance(payload, dict):
        return [f"Root value must be a JSON object, got {type(payload).__name__}"]

    properties = schema.get("properties", {})
    allow_additional = schema.get("additionalProperties", True)

    if allow_additional is False:
        for key in payload:
            if key not in properties:
                errors.append(f"Unknown property '{key}'")

    for key, value in payload.items():
        if key not in properties:
            continue
        prop_schema = properties[key]
        expected_type = prop_schema.get("type")

        if expected_type == "boolean":
            if not isinstance(value, bool):
                errors.append(f"{key}: expected boolean, got {type(value).__name__}")
        elif expected_type == "string":
            if not isinstance(value, str):
                errors.append(f"{key}: expected string, got {type(value).__name__}")
            elif "enum" in prop_schema and value not in prop_schema["enum"]:
                errors.append(f"{key}: '{value}' not in enum {prop_schema['enum']}")
        elif expected_type == "number":
            # In Python, bool is a subclass of int
            if isinstance(value, bool) or not isinstance(value, (int, float)):
                errors.append(f"{key}: expected number, got {type(value).__name__}")
            elif not math.isfinite(float(value)):
                errors.append(f"{key}: must be finite")
            else:
                num = float(value)
                if "minimum" in prop_schema and num < prop_schema["minimum"]:
                    errors.append(f"{key}: {num} < minimum {prop_schema['minimum']}")
                if "maximum" in prop_schema and num > prop_schema["maximum"]:
                    errors.append(f"{key}: {num} > maximum {prop_schema['maximum']}")

    return errors


def verify_schema_matches_swift(schema: dict[str, Any], parsed: dict[str, Any]) -> list[str]:
    errors: list[str] = []

    if schema.get("$schema") != "https://json-schema.org/draft/2020-12/schema":
        errors.append("Schema $schema must be Draft 2020-12")
    if schema.get("type") != "object":
        errors.append("Schema root type must be 'object'")
    if schema.get("additionalProperties") is not True:
        errors.append("Schema additionalProperties must be true for forward compatibility")

    props = schema.get("properties")
    if not isinstance(props, dict):
        return errors + ["Schema properties must be an object"]

    stored_props: dict[str, str] = parsed["stored_props"]
    defaults: dict[str, Any] = parsed["defaults"]
    allowed_arrays: dict[str, list[str]] = parsed["allowed_arrays"]
    ranges: dict[str, tuple[float, float]] = parsed["ranges"]

    swift_keys = set(stored_props.keys())
    schema_keys = set(props.keys())

    missing_in_schema = sorted(swift_keys - schema_keys)
    extra_in_schema = sorted(schema_keys - swift_keys)
    if missing_in_schema:
        errors.append(f"Properties missing in schema: {missing_in_schema}")
    if extra_in_schema:
        errors.append(f"Extra properties in schema not in ShaleConfig: {extra_in_schema}")

    for key in sorted(swift_keys & schema_keys):
        swift_type = stored_props[key]
        prop_schema = props[key]
        expected_json_type = SWIFT_TO_JSON_TYPE[swift_type]

        if prop_schema.get("type") != expected_json_type:
            errors.append(
                f"{key}: schema type {prop_schema.get('type')!r} != {expected_json_type!r}"
            )

        if key not in defaults:
            errors.append(f"{key}: missing default in ShaleConfig.init")
        else:
            schema_default = prop_schema.get("default")
            swift_default = defaults[key]
            if expected_json_type == "number":
                if (
                    isinstance(schema_default, bool)
                    or not isinstance(schema_default, (int, float))
                    or float(schema_default) != float(swift_default)
                ):
                    errors.append(f"{key}: schema default {schema_default!r} != {swift_default!r}")
            elif schema_default != swift_default:
                errors.append(f"{key}: schema default {schema_default!r} != {swift_default!r}")

        if key in PROP_TO_ALLOWED_CONST:
            const_name = PROP_TO_ALLOWED_CONST[key]
            swift_enum = allowed_arrays.get(const_name)
            schema_enum = prop_schema.get("enum")
            if schema_enum != swift_enum:
                errors.append(f"{key}: schema enum {schema_enum!r} != Swift {const_name} {swift_enum!r}")

        if key in PROP_TO_RANGE_CONST:
            const_name = PROP_TO_RANGE_CONST[key]
            swift_min, swift_max = ranges[const_name]
            if prop_schema.get("minimum") != swift_min:
                errors.append(f"{key}: schema minimum {prop_schema.get('minimum')!r} != {swift_min!r}")
            if prop_schema.get("maximum") != swift_max:
                errors.append(f"{key}: schema maximum {prop_schema.get('maximum')!r} != {swift_max!r}")

    return errors


def run_sample_validations(schema: dict[str, Any]) -> list[str]:
    failures: list[str] = []

    defaults_payload = {
        key: prop["default"] for key, prop in schema["properties"].items()
    }
    valid_samples = [
        ("defaults", defaults_payload),
        (
            "partial_with_unknown_key",
            {
                "theme": "Rosé Pine",
                "fontSize": 18,
                "futureExperimentalFlag": True,
            },
        ),
        (
            "exact_bounds",
            {
                "fontSize": 12.0,
                "contentPadding": 64.0,
                "windowTransparency": 0.85,
                "titleBarStyle": "Transparent",
            },
        ),
    ]

    for name, payload in valid_samples:
        errs = validate_payload_against_schema(payload, schema)
        if errs:
            failures.append(f"Valid sample '{name}' unexpectedly failed: {errs}")

    invalid_samples = [
        ("non_object_root", ["not", "an", "object"]),
        ("fontSize_too_low", {"fontSize": 11.5}),
        ("fontSize_too_high", {"fontSize": 22.5}),
        ("contentPadding_too_low", {"contentPadding": 8}),
        ("contentPadding_too_high", {"contentPadding": 80}),
        ("windowTransparency_negative", {"windowTransparency": -0.01}),
        ("windowTransparency_too_high", {"windowTransparency": 0.9}),
        ("invalid_theme", {"theme": "Monokai"}),
        ("invalid_view_mode", {"defaultViewMode": "Reader"}),
        ("invalid_title_bar_style", {"titleBarStyle": "Acrylic"}),
        ("wrong_type_number", {"fontSize": "15"}),
        ("wrong_type_bool", {"showOutlineByDefault": "true"}),
        ("wrong_type_string", {"theme": 42}),
    ]

    for name, payload in invalid_samples:
        errs = validate_payload_against_schema(payload, schema)
        if not errs:
            failures.append(f"Invalid sample '{name}' unexpectedly passed")

    return failures


def main() -> int:
    schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
    swift_text = SWIFT_PATH.read_text(encoding="utf-8")
    parsed = parse_swift_config(swift_text)

    errors = verify_schema_matches_swift(schema, parsed)
    errors.extend(run_sample_validations(schema))

    if errors:
        print("Schema validation FAILED:", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    prop_count = len(schema["properties"])
    print(f"OK: docs/config.schema.json matches ShaleConfig.swift ({prop_count} properties) and all sample checks passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
