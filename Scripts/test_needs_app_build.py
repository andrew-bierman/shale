"""Unit tests for Scripts/needs-app-build.sh."""
from __future__ import annotations

import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "Scripts/needs-app-build.sh"


def needs_app_build(stdin: str) -> str:
    result = subprocess.run(["bash", str(SCRIPT)], input=stdin, capture_output=True, text=True, check=True)
    return result.stdout


class NeedsAppBuildTests(unittest.TestCase):
    def test_paths_that_reach_the_app_build(self) -> None:
        for path in (
            "App/ContentView.swift",
            "App/Assets.xcassets/AppIcon.appiconset/Contents.json",
            "QuickLookExtension/PreviewViewController.swift",
            "UITests/ShaleUITests.swift",
            "Tests/QuickLookTests/PreviewViewControllerTests.swift",
            "Sources/ShaleCore/MarkdownDocument.swift",
            "project.yml",
            "Package.swift",
            "Package.resolved",
            ".github/workflows/ci.yml",
            "Scripts/needs-app-build.sh",
        ):
            with self.subTest(path=path):
                self.assertEqual(needs_app_build(f"{path}\n"), "true\n")

    def test_paths_that_do_not(self) -> None:
        for path in (
            "README.md",
            "docs/ROADMAP.md",
            "docs/App/notes.md",
            "Tests/ShaleCoreTests/OutlineParserTests.swift",
            "Scripts/check-version.sh",
            ".github/workflows/testflight.yml",
            "Application/file.swift",
            "docs/project.yml",
            "Package.swift.md",
        ):
            with self.subTest(path=path):
                self.assertEqual(needs_app_build(f"{path}\n"), "false\n")

    def test_one_match_anywhere_is_enough(self) -> None:
        self.assertEqual(needs_app_build("README.md\ndocs/a.md\nApp/My File.swift\nLICENSE\n"), "true\n")

    def test_empty_diff(self) -> None:
        self.assertEqual(needs_app_build(""), "false\n")

    def test_last_line_without_newline_is_read(self) -> None:
        self.assertEqual(needs_app_build("README.md\nApp/ContentView.swift"), "true\n")

    def test_every_source_path_in_project_yml_is_covered(self) -> None:
        # Only the block-list forms this file uses: "- path: X" and a bare "- X" under "sources:".
        lines = (ROOT / "project.yml").read_text(encoding="utf-8").splitlines()
        sources: list[str] = []
        indent = -1
        for line in lines:
            depth = len(line) - len(line.lstrip())
            if line.strip() == "sources:":
                indent = depth
            elif indent >= 0 and line.strip() and depth <= indent:
                indent = -1
            elif indent >= 0 and (match := re.match(r"\s*- (?:path: )?(\S+)$", line)):
                sources.append(match.group(1))
        self.assertIn("App", sources)
        self.assertIn("UITests", sources)
        for source in sources:
            with self.subTest(source=source):
                path = source if source.endswith(".swift") else f"{source}/New.swift"
                self.assertEqual(needs_app_build(f"{path}\n"), "true\n")


if __name__ == "__main__":
    unittest.main()
