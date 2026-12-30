# BRIEF — Shale (andrew-bierman/shale): own the backlog autonomously

You are the Gemini 4 Neon coding agent taking over Shale (native SwiftUI Markdown viewer/editor for macOS, iPadOS, iOS). Andrew must NOT have to manage Shale chats or QA it by hand. Work end to end: Compound Engineering (brainstorm, plan, work, review, compound), Gitmoji commits, no AI attribution, merge with `--merge` only after checks + independent review.

Repo: this directory (~/Code/shale), branch main at e11a390. Chief of Staff cloned it fresh.

## Current state (verified 2026-12-17 ~1:40 PM MT)
- Open GitHub issues: only #28 "E2E coverage: QA walkthrough flows to codify (2026-12-17)" from Startup QA Bot. Open PRs: none.
- docs/ROADMAP.md milestones M1–M5; .beads/issues.jsonl lists vl-* roadmap beads (verify which are actually implemented on main before building anything — several were shipped in PRs #17–#26).
- CI IS RED FOR BILLING, NOT CODE: the macos-15 `verify` job fails with "The job was not started because recent account payments have failed or your spending limit needs to be increased." (run 50115229722). Do not burn time "fixing" CI YAML for this; record it as an owner billing blocker. Shale is Apple-only: it cannot build on Linux, and mac-mini is ON HOLD — do NOT touch mac-mini, nzxt, or mbp.

## Objectives
1. Read #28 fully and implement as much of the S1–S9 flow list as is possible without the device farm: add an XCUITest target (ShaleUITests) in project.yml + real-file fixtures under Tests/ fixtures, covering S1 launch/open, S2 view modes, S3 edit/save/external reload + conflict, S4 checklist toggle, S5 config file, S6 window controls, S7 streaming repair, S8 Quick Look. Tests must drive the real app against real files on disk (no mocks). Make the UI test target compile-ready for macos-15 CI so it runs as soon as runner billing is restored.
2. Add Linux-runnable coverage where honestly possible (e.g. pure-Swift ShaleCore logic exercised by the flows: file open/save round trip, external reload policy, task toggle writeback, stream repair) — but do not pretend Linux runs the UI.
3. Audit ROADMAP M2–M5 against main and pick the top genuinely-unimplemented, unblocked item; implement it with tests if capacity remains.
4. Open a PR, get an independent review (research subagent), and merge with `--merge` when green locally (swift build is not available here — say so honestly in the PR; note CI billing block).
5. Keep HANDOFF.md and REPORT.md (<=15 lines) in this directory current.

## Hard rules
- Never touch mac-mini, nzxt, or mbp. Never restart Rex. Never use /tmp.
- Do not close #28 until the flows are codified; comment progress on #28.
