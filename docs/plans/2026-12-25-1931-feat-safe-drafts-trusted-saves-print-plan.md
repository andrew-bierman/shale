---
title: "Shale: Safe Drafts, Trusted Saves and Print - Plan"
type: feat
date: 2026-12-25
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# Shale: Safe Drafts, Trusted Saves and Print - Plan

## Goal Capsule

- **Objective:** A person never loses text they typed in Shale, can get back to a recent file on iPhone and iPad, is only warned about outside changes that really happened, and can print or export a page that looks like the preview.
- **Means:** Keep untitled text and recent files on iOS (KTD1, KTD2), teach the file watcher about Shale's own writes (KTD3), lay out PDF pages by block (KTD4), and run every macOS UI test in CI (KTD6).
- **Authority hierarchy:** Requirements R1-R16 win on behavior, KTD1-KTD6 on mechanism. Units carry only local deltas.
- **Stop conditions:** Stop and report if a change needs a signing identity, an App Store Connect step or a new provisioning profile, or if a fix could overwrite or drop a person's text.
- **Execution profile:** Four PRs. Each may be built on the branch of the PR it waits on. PR2 to PR4 also wait for PR #83 and PR #84.
- **Finisher:** `ce-work` implements each PR, runs `ce-code-review`, fixes findings and gets checks green. It then leaves the PR open for the owner's yes. Do not merge: a push to `main` that touches `App/`, `QuickLookExtension/`, `Sources/`, `Scripts/`, `Package.*`, `project.yml` or `testflight.yml` uploads to TestFlight.

---

## Product Contract

### Summary

On iPhone and iPad, Shale throws away an untitled document without asking and remembers no files between launches.
On the Mac it can mistake its own save for someone else's edit, and CI runs only one of its macOS test classes.
This plan fixes those, adds Print, and makes PDF export carry tables, struck text, links and diagrams.

### Problem Frame

Everything below was read at `7c1d870`, the head of `main`.

- **Lost drafts.** `IOSDocumentSession.newDocument()` and `open(_:)` call `closeFile()`, which returns `true` when there is no file, and then replace `document`. Untitled text is gone. `save()` returns `false` without a file, so moving to the background keeps nothing either.
- **No way back.** `IOSDocumentRootView` has no recents, no stored bookmark and no scene state.
- **False conflicts.** `ShaleApp` passes no `savedText` on macOS, so `DocumentFileWatcher.lastDiskText` moves only when `checkDisk()` sees disk text equal to editor text. Press Command-S and type within the 150 ms debounce: disk differs from both, and `ExternalFileSyncPolicy.evaluate` answers `.conflict` for the app's own write. Choosing Reload then discards the new typing. `SiblingWorkspace` on iOS has the same gap.
- **Thin exports.** `MarkdownPDFRenderer` draws one attributed string with `CTFrameDraw`. Tables become tab-separated lines, link attributes make no PDF links, and Mermaid and `[!NOTE]` markers print as source. There is no Print command at all.
- **Tests that do not run.** CI runs `MacConfigHoldUITests` only, so `testS1` to `testS7` and `testN9` never prove macOS open, edit, save or reload. No UI test touches Replace, export, a macOS conflict or Quick Look.
- **Tests that cannot fail.** `testS7` asserts text that was visible before the append, and `run_ql_smoke` passes with zero thumbnails.

### Requirements

**Drafts and recent files on iPhone and iPad**

- R1. New Document, Open, Open Recent and opening a file from another app never discard untitled text without a choice of Save, Discard or Cancel.
- R2. Untitled text survives backgrounding, termination by the system and a relaunch.
- R3. A window returns to the file it had open. A file that cannot be reached says so and leaves a usable blank document.
- R4. The More menu lists up to ten recent files, opens one in place, and can clear the list.
- R5. Saving or discarding a draft removes Shale's copy of it.

**Trusted saves**

- R6. Shale's own write never raises "File Changed on Disk", even when typing continues during the save.
- R7. A real outside change during unsaved edits still raises the conflict on macOS, and both choices end with exactly the chosen text on disk.

**Print and export**

- R8. File > Print and Command-P print the document on macOS, and Print is in Share & Export on iPhone and iPad.
- R9. PDF and print show table grids with column alignment, struck text, shaded code, titled alerts and working links.
- R10. A Mermaid diagram that the preview can draw appears as a diagram in PDF and print. One that cannot be drawn appears as its source.
- R11. PDF pages use A4 where the region uses metric paper, and US Letter elsewhere. Print uses the paper chosen in the print dialog.

**Find and Quick Look**

- R12. Command-G and Shift-Command-G step through matches while Find is open.
- R13. Replace and Replace All work from Preview in one step, and Replace All reports how many it changed.
- R14. Quick Look shows a file that is not valid UTF-8 as readable text with a short notice, instead of failing.

**Proof**

- R15. CI runs every macOS UI test class, and each assertion can fail for the reason it names.
- R16. A real exported PDF, read back from disk, proves R9 to R11.

### Key Decisions

- **Drafts and recents come first (planner's proposal).** Losing typed text is the worst thing an editor can do. Governs R1-R5.
- **Drafts are a safety net, not a library.** Only never-saved text is kept, one file per window, and never listed as a document. This respects the "no vault bloat" rule in `AGENTS.md`. Governs R2, R5.
- **Print shares the PDF pages (planner's proposal).** Governs R8-R11.
- **Exports never fetch images.** They keep the alt text, and link it when the source is `https`. Governs R9.

### Key Flows

- F1. Leave an untitled document
  - **Trigger:** Untitled text exists and the person chooses New, Open, a recent file, or a file in another app.
  - **Steps:** A dialog offers Save, Discard and Cancel. Save opens the file exporter, then continues. Discard deletes the draft and continues. Cancel changes nothing.
  - **Covered by:** R1, R5

### Acceptance Examples

- AE1. Covers R1. Given untitled text "keep me", choosing New Document and then Cancel leaves "keep me" in the editor.
- AE2. Covers R2. Given untitled text, terminate and relaunch: the text is back. After Save it is on disk once, and the next launch shows no draft.
- AE3. Covers R6. Given an open Mac file, Command-S followed at once by typing shows no alert, and the next save holds all of the text.
- AE4. Covers R7. Given unsaved Mac edits and an outside append, Keep Local Edits then Command-S leaves the local text on disk. Reload from Disk leaves the outside text.
- AE5. Covers R9, R10. Given `docs/fixtures/e2e-fixture.md`, the PDF has a ruled table, no line that starts `flowchart LR`, and the word "Note" in place of `[!NOTE]`.

### Scope Boundaries

- Issue #82 and PR #84: the macOS lock-up in Inline mode. PR #84 changes `ci.yml`, `App/ContentView.swift`, `App/InlineMarkdownEditor.swift` and `UITests/MacEditorProbeUITests.swift`. Do not work on the cause, and do not remove its temporary probes.
- PR #83: review fixes in `UITests/AppFollowupUITests.swift`.
- Issue #65: App Review answers, store submission and release tags belong to the owner. Leave version numbers alone.
- Later: moving preview parsing off the main thread, which is best measured after issue #82 is fixed.
- Out: relative images in preview, LaTeX layout in PDF, Spotlight, Shortcuts, sync.

### Open Questions

- Deferred, owner's: should a fresh launch with no window state reopen the last file? Default: no, show a blank document with recents in the menu.
- Deferred, owner's: how long to keep an unclaimed draft. Default: until it is saved or discarded.

---

## Planning Contract

### Key Technical Decisions

- KTD1. **One UTF-8 file per untitled window.** Write it atomically to `Application Support/Drafts/<window id>.md` on the existing 800 ms save delay and when the scene leaves the foreground. Keep the window id in `@SceneStorage`. A launch without an id adopts the newest draft that no live window owns. Put the store in `ShaleCore` with an injected directory, so it is tested with real files.
- KTD2. **Bookmarks for recents and restore.** On iOS a bookmark made while access is open restores access later. Store bookmark data, display name and date in `UserDefaults`, never in `config.json`. Refresh stale bookmarks after a successful open.
- KTD3. **A ledger of Shale's own writes.** `MarkdownDocument.fileWrapper` and `MarkdownFile.contents(forType:)` record a hash of the bytes, keyed by document identity, in a small locked `Sendable` type in `ShaleCore`. When `checkDisk()` finds bytes that match a recorded write, they become the new baseline, and that entry and all older ones are dropped, so an entry vouches once. Drop the rest when the document closes. `ExternalFileSyncPolicy` stays pure and takes the answer as an argument.
- KTD4. **Lay out PDF by block, still with Core Text.** Replace the single frame with blocks that measure and draw themselves: text, table, figure. A table breaks between rows and repeats its header. Draw strike lines and code shading from line geometry, and add links with `CGContext.setURL(_:for:)`. Keep text selectable. No web view.
- KTD5. **Figures come from the app.** `ShaleCore` has no MermaidKit dependency, so the renderer takes a map from diagram source to a rendered image. The app fills it on the main actor with `ImageRenderer` over `MermaidView`, before the detached render starts.
- KTD6. **macOS UI tests run as one CI job with no class filter.** Keep PR #84's ad-hoc signing settings and time limits.

### Assumptions

- Whether XCUITest `terminate()` keeps `@SceneStorage` is not known. If it does not, let the test pass the window id through the launch environment, as `SHALE_OPEN_FILE` does.
- The macOS sandbox needs `com.apple.security.print` in `App/Shale.entitlements`. That is a code change and needs no new profile. Name it in the PR.
- `NSDocument` may show its own "changed by another application" sheet after Keep Local Edits. U4 finds out. If it appears, one choice must be enough.

### Risks & Dependencies

| Risk | Mitigation |
| --- | --- |
| A Swift build needs a Mac | The repository is public, so hosted macOS jobs are the proof. They take about 35 minutes: push once per finished unit |
| PR #84 lands in another shape | Rebase PR2 on it and only widen its test selection |
| iPad simulators deliver hardware keys to one test only | Name new iOS classes to sort after `ShaleUITests`, and use touch |
| The PDF rewrite loses text | Keep every existing PDF test unchanged |

### Sources

- `AGENTS.md` for native SwiftUI containers, platform parity and Swift 6 rules.
- `Tests/ShaleCoreTests/SavePolicyTests.swift` and `MarkdownTextRendererTests.swift` for the style to extend.

---

## Implementation Units

### PR1: Never lose a draft on iPhone and iPad

Waits on: nothing. Keep edits to `App/ContentView.swift` inside the iOS More menu, because PR #84 edits other parts of that file.

### U1. Draft store and leave dialog

- **Goal:** F1 works, and untitled text survives a relaunch.
- **Requirements:** R1, R2, R5
- **Dependencies:** none
- **Files:** new `Sources/ShaleCore/DraftStore.swift`, `App/IOSDocumentSession.swift`, `App/ShaleApp.swift`, new `Tests/ShaleCoreTests/DraftStoreTests.swift`, new `UITests/TouchDraftUITests.swift`, `docs/PRIVACY.md`
- **Approach:** Per KTD1. Route New, Open, `onOpenURL` and recents through one method that first settles the untitled text. Use `.confirmationDialog`. Delete the draft only after the saved file opens with the same text. Add one line to the privacy page: untitled text is kept on the device until saved or discarded.
- **Test scenarios:**
  - AE1, AE2, and Discard followed by a relaunch shows a blank page.
  - A file opened from another app while a draft exists shows the dialog first.
  - Two windows never share or delete each other's draft.
  - A failed write keeps the text in the editor and is retried on the next change.
- **Verification:** No code path assigns a new `document` while unsettled untitled text exists.

### U2. Recents and window restore

- **Goal:** A window comes back to its file, and a recent file is two taps away.
- **Requirements:** R3, R4
- **Dependencies:** U1
- **Files:** new `Sources/ShaleCore/RecentFiles.swift`, `App/IOSDocumentSession.swift`, `App/ShaleApp.swift`, `App/ContentView.swift`, new `Tests/ShaleCoreTests/RecentFilesTests.swift`, `UITests/TouchDraftUITests.swift`
- **Approach:** Per KTD2. Add an "Open Recent" submenu under "Open File". Show the parent folder when two names match. Resolve bookmarks off the main actor.
- **Test scenarios:**
  - Open two fixtures, open the first from Open Recent, edit it, and read the edit from disk.
  - Delete a recent file, choose it: a message names it, the row goes away, and the current document is untouched.
  - The eleventh file drops the oldest. Reopening one adds no duplicate.
  - Relaunch returns to the open file. Clear Recents empties the menu and leaves files alone.
- **Verification:** `testS10` still passes: a first launch shows the editor and no picker.

### PR2: Trust saves on the Mac

Waits on: PR #83 and PR #84 to merge first.

### U3. Own-write ledger

- **Goal:** Only real outside changes raise a conflict.
- **Requirements:** R6
- **Dependencies:** none
- **Files:** new `Sources/ShaleCore/OwnWriteLedger.swift`, `Sources/ShaleCore/MarkdownDocument.swift`, `Sources/ShaleCore/ExternalFileSyncPolicy.swift`, `App/DocumentFileWatcher.swift`, `App/IOSDocumentSession.swift`, `App/WikiPreview.swift`, `Tests/ShaleCoreTests/ExternalFileSyncPolicyTests.swift`
- **Approach:** Per KTD3. A match updates `lastDiskText` and raises nothing. Check that `document.identity` stays the same across SwiftUI's document copies before keying on it. If it does not, key on the file URL.
- **Execution note:** Write the failing policy test for the race first.
- **Test scenarios:**
  - Saved text on disk, newer editor text, older baseline: no conflict, and the baseline moves.
  - An outside write after our write, with unsaved edits: conflict.
  - An outside write that puts back an older saved version is not taken for our own.
- **Verification:** The 0.6 s settling wait in `testS3` can go, and the test still passes.

### U4. Full macOS UI suite in CI

- **Goal:** macOS open, edit, save, reload, conflict and Find are proven on every PR.
- **Requirements:** R6, R7, R15
- **Dependencies:** U3
- **Files:** `.github/workflows/ci.yml`, `UITests/ShaleUITests.swift`, `UITests/NativeChromeUITests.swift`, new `UITests/MacFileSafetyUITests.swift`, `CONTRIBUTING.md`
- **Approach:** Per KTD6. Fix a test that fails on the runner. Never skip or narrow it. If one hits issue #82, stop and report it there. Make `testS7` wait for the appended code to appear, and make `testS6` check the toolbar and the reached heading.
- **Test scenarios:**
  - AE3, repeated ten times in one launch.
  - AE4 for both choices, plus Decide Later followed by the toolbar menu.
  - `testS7`: the appended `streamingLine` shows in the preview while the fence is still open.
- **Verification:** The job log lists every class in `UITests` that builds for macOS. A trial revert of U3 makes AE3 fail.

### PR3: Print and faithful PDF

Waits on: PR2 to merge first. Build on its branch until then.

### U5. Block PDF layout

- **Goal:** A PDF reads like the preview.
- **Requirements:** R9, R11
- **Dependencies:** none
- **Files:** `Sources/ShaleCore/MarkdownPDFRenderer.swift`, new `Sources/ShaleCore/PDFTableLayout.swift`, `Sources/ShaleCore/MarkdownExportDocument.swift`, `Tests/ShaleCoreTests/MarkdownTextRendererTests.swift`, new `Tests/ShaleCoreTests/PDFLayoutTests.swift`
- **Approach:** Per KTD4. Carry the image source into the export model. Take the page size as a public argument with a region default.
- **Test scenarios:**
  - A 60-row table spans pages, repeats its header, and keeps every cell in the extracted text.
  - A cell longer than a page, an empty cell and a 12-column table all finish without `paginationStalled`.
  - `https`, `mailto` and unsafe links: the first two are PDF link annotations, the last is plain text.
  - Struck text draws different pixels from the same text unstruck.
  - Metric region gives A4, US region gives Letter.
- **Verification:** All earlier PDF tests pass unchanged.

### U6. Diagrams and alerts in PDF

- **Goal:** No raw Mermaid or `[!NOTE]` in a page someone hands out.
- **Requirements:** R9, R10
- **Dependencies:** U5
- **Files:** `App/DocumentExport.swift`, `App/ContentView.swift`, `Sources/ShaleCore/MarkdownExportDocument.swift`, `Sources/ShaleCore/MarkdownHTMLRenderer.swift`, `Sources/ShaleCore/MarkdownRichTextRenderer.swift`, their tests
- **Approach:** Per KTD5. Read alerts with `AlertParser` so every export shows the title. Scale a figure to the page and keep it whole. HTML keeps diagram source in a labelled code block.
- **Test scenarios:** AE5; an invalid diagram falls back to source; dark appearance still exports dark ink on white paper; HTML alerts have a title and no `[!`.
- **Verification:** Exporting leaves the document and its undo stack unchanged.

### U7. Print, with export E2E

- **Goal:** Command-P works, and exports are proven end to end.
- **Requirements:** R8, R11, R16
- **Dependencies:** U4, U6
- **Files:** `App/DocumentExport.swift`, `App/ShaleApp.swift`, `App/ContentView.swift`, `App/Shale.entitlements`, new `UITests/ExportUITests.swift`, `README.md`
- **Approach:** On macOS replace the `.printItem` command group and run a `PDFDocument` print operation, laid out again for the chosen paper. On iOS use `UIPrintInteractionController`. Add Print to the command palette and the shortcut table.
- **Test scenarios:**
  - macOS: Save as PDF through the real save panel, then read the file with PDFKit and check AE5.
  - macOS: Command-P opens the print sheet, and Cancel returns to a usable editor.
  - iPhone and iPad: Print shows the system print screen.
  - Cancelling a save panel leaves no file and no alert.
- **Verification:** The test reads files that the running app wrote, not renderer output made inside the test.

### PR4: Find and Quick Look

Waits on: PR3 to merge first, because both edit `App/ContentView.swift`. Build on its branch until then.

### U8. Find that keeps up

- **Goal:** Find behaves like other Mac and iPad editors.
- **Requirements:** R12, R13
- **Dependencies:** U4
- **Files:** `App/DocumentFind.swift`, `App/ContentView.swift`, `App/ShaleApp.swift`, `UITests/NativeChromeUITests.swift`, `README.md`
- **Approach:** From Preview, switch to the editor, wait until `SourceEditorAccess.displays` is true, then replace, instead of asking for a second click. Announce the result line to VoiceOver. A replace stays one undo step.
- **Test scenarios:** Replace All from Preview changes both needles on disk after a save and reports 2; one undo restores the text; Command-G wraps from the last match to the first; a regex with `$1` and a literal `$1` both do what the footer says; an invalid pattern disables both buttons.
- **Verification:** The string "Show the editor and finish typing" appears only while an input method is composing.

### U9. Quick Look proof and fallback

- **Goal:** Space in Finder always shows something useful, and a test proves it.
- **Requirements:** R14, R15
- **Dependencies:** none
- **Files:** `QuickLookExtension/PreviewViewController.swift`, `project.yml`, new `Tests/QuickLookTests/PreviewViewControllerTests.swift`, `Scripts/verify-local.sh`, `.github/workflows/ci.yml`
- **Approach:** Decode with `SaveDiskState.decoding`, and show a one-line notice above lossy text. Over 2 MB, show the first part at a line break and say so. Add a macOS unit-test target that compiles the controller. Make `run_ql_smoke` fail on zero output.
- **Test scenarios:** The real controller, given fixture files, shows the fixture heading and table through accessibility; Latin-1, UTF-8 with a byte order mark, empty and 5 MB files each finish within a set time; a second call replaces the first preview.
- **Verification:** The new target runs in the macOS CI job.

---

## Verification Contract

| Check | Command | Where |
| --- | --- | --- |
| Version rule | `./Scripts/check-version.sh` | anywhere |
| Docs and packaging | `./Scripts/check-docs-and-packaging.sh` | anywhere |
| Core tests | `nice -n 10 swift test` | macOS or CI |
| Builds | `xcodegen generate`, then the two `xcodebuild` lines in `AGENTS.md` | macOS or CI |
| iPhone, iPad and macOS UI tests | the jobs in `.github/workflows/ci.yml` | CI |

A skipped or filtered job is not evidence. Record the tested SHA in each PR.

### Polish checklist

- Recents, the draft dialog and the print action work in portrait, landscape, Split View and the largest text size.
- Every new control has a VoiceOver label. Long and right-to-left file names fit the menu.
- PDF pages are checked by eye in light and dark, A4 and Letter, with a wide table, a tall diagram and a long code line.
- Zen, a hidden title bar and an open Find panel still leave a way to answer every alert.

## Definition of Done

- R1-R16 are met, and each acceptance example has a named automated test.
- Every PR has a completed `ce-code-review` with no open P0-P2 finding and green checks, and waits open for the owner's merge.
- `README.md`, `docs/ROADMAP.md` and `docs/PRIVACY.md` match what the PRs do.
- No test was skipped, narrowed or removed. Abandoned attempts and debug output are gone from the diff.
- The final report lists the owner's steps: merging, the print entitlement, issue #65 and the two open questions.
