import Foundation
import Testing
@testable import ShaleCore

@Suite("Save policy")
struct SavePolicyTests {
    private static let saved = "# Plan\n- [ ] Step 1"
    private static let edited = "# Plan\n- [ ] Step 1\nlocal edit"
    private static let external = "# Plan\n- [x] Step 1"

    private func decide(
        current: String,
        disk: SaveDiskState,
        hasUnsavedChanges: Bool = true,
        keepingLocalEdits: Bool = false,
        autoReloadsWhenClean: Bool = true
    ) -> SaveDecision {
        ExternalFileSyncPolicy.saveDecision(
            lastDiskText: Self.saved,
            currentText: current,
            disk: disk,
            hasUnsavedChanges: hasUnsavedChanges,
            keepingLocalEdits: keepingLocalEdits,
            autoReloadsWhenClean: autoReloadsWhenClean
        )
    }

    // MARK: Nothing pending

    @Test("Skips every disk state when nothing is pending")
    func skipsWithoutUnsavedChanges() {
        let disks: [SaveDiskState] = [
            .text(Self.saved),
            .text(Self.external),
            .undecodable(lossyText: "\u{FFFD}"),
            .missing,
            .unverifiable,
        ]
        for disk in disks {
            for current in [Self.saved, Self.edited] {
                for keepingLocalEdits in [false, true] {
                    #expect(
                        decide(
                            current: current,
                            disk: disk,
                            hasUnsavedChanges: false,
                            keepingLocalEdits: keepingLocalEdits
                        ) == .skip
                    )
                }
            }
        }
    }

    // MARK: Disk unchanged

    @Test("Writes edits when the disk still holds the last saved text")
    func writesEditsOverUnchangedDisk() {
        #expect(decide(current: Self.edited, disk: .text(Self.saved)) == .write)
        #expect(decide(current: Self.edited, disk: .text(Self.saved), keepingLocalEdits: true) == .write)
    }

    @Test("Writes when text equals the saved text and the disk is unchanged")
    func writesUndoneEditOverUnchangedDisk() {
        #expect(decide(current: Self.saved, disk: .text(Self.saved)) == .write)
        #expect(decide(current: Self.saved, disk: .text(Self.saved), autoReloadsWhenClean: false) == .write)
    }

    // MARK: Disk changed

    @Test("Adopts newer disk text instead of overwriting it when the editor has no edits of its own")
    func adoptsDiskWhenTextMatchesLastSave() {
        // Typed then undone: the document still counts as unsaved, but the text is the saved text.
        #expect(decide(current: Self.saved, disk: .text(Self.external)) == .adoptDisk(Self.external))
    }

    @Test("Asks instead of adopting when automatic reload is not allowed")
    func asksWhenAutoReloadIsOff() {
        #expect(
            decide(current: Self.saved, disk: .text(Self.external), autoReloadsWhenClean: false)
                == .conflict(diskText: Self.external)
        )
    }

    @Test("Reports a conflict when both the editor and the disk diverged")
    func conflictsWhenBothDiverged() {
        #expect(decide(current: Self.edited, disk: .text(Self.external)) == .conflict(diskText: Self.external))
        #expect(
            decide(current: Self.edited, disk: .text(Self.external), autoReloadsWhenClean: false)
                == .conflict(diskText: Self.external)
        )
    }

    @Test("Writes when the disk already holds the editor text")
    func writesWhenDiskMatchesEditor() {
        #expect(decide(current: Self.edited, disk: .text(Self.edited)) == .write)
        #expect(decide(current: Self.edited, disk: .text(Self.edited), keepingLocalEdits: true) == .write)
    }

    @Test("Never writes over changed disk text without an explicit choice")
    func neverWritesOverChangedDisk() {
        for current in [Self.saved, Self.edited] {
            for autoReloadsWhenClean in [false, true] {
                let decision = decide(
                    current: current,
                    disk: .text(Self.external),
                    autoReloadsWhenClean: autoReloadsWhenClean
                )
                #expect(decision != .write)
                #expect(decision != .skip)
            }
        }
    }

    // MARK: Explicit "keep local edits"

    @Test("Keep local edits writes over the disk text the user chose to replace")
    func keepLocalWritesOverResolvedDiskText() {
        // The session records the conflicting disk text as the last disk text before saving.
        let decision = ExternalFileSyncPolicy.saveDecision(
            lastDiskText: Self.external,
            currentText: Self.edited,
            disk: .text(Self.external),
            hasUnsavedChanges: true,
            keepingLocalEdits: true
        )
        #expect(decision == .write)
    }

    @Test("Keep local edits asks again when the disk changed after the choice")
    func keepLocalConflictsWhenDiskChangedAgain() {
        let newer = Self.external + "\nagain"
        let decision = ExternalFileSyncPolicy.saveDecision(
            lastDiskText: Self.external,
            currentText: Self.edited,
            disk: .text(newer),
            hasUnsavedChanges: true,
            keepingLocalEdits: true
        )
        #expect(decision == .conflict(diskText: newer))
    }

    @Test("Keep local edits never silently adopts disk text")
    func keepLocalNeverAdopts() {
        #expect(
            decide(current: Self.saved, disk: .text(Self.external), keepingLocalEdits: true)
                == .conflict(diskText: Self.external)
        )
    }

    // MARK: Disk unreadable

    @Test("A missing file is written, since nothing on disk can be lost")
    func writesWhenFileIsMissing() {
        #expect(decide(current: Self.edited, disk: .missing) == .write)
        #expect(decide(current: Self.saved, disk: .missing) == .write)
        #expect(decide(current: Self.edited, disk: .missing, keepingLocalEdits: true) == .write)
    }

    @Test("A file that cannot be read is written, as its content is unknown")
    func writesWhenFileIsUnverifiable() {
        #expect(decide(current: Self.edited, disk: .unverifiable) == .write)
        #expect(decide(current: Self.saved, disk: .unverifiable) == .write)
        #expect(decide(current: Self.edited, disk: .unverifiable, keepingLocalEdits: true) == .write)
    }

    @Test("Bytes that are not UTF-8 are never overwritten without an explicit choice")
    func conflictsOnUndecodableDisk() {
        let lossy = "caf\u{FFFD}"
        #expect(decide(current: Self.edited, disk: .undecodable(lossyText: lossy)) == .conflict(diskText: lossy))
        #expect(decide(current: Self.saved, disk: .undecodable(lossyText: lossy)) == .conflict(diskText: lossy))
        #expect(
            decide(current: Self.saved, disk: .undecodable(lossyText: lossy), autoReloadsWhenClean: false)
                == .conflict(diskText: lossy)
        )
        // Even when the lossy text happens to equal the last saved text, the bytes are not ours.
        #expect(
            decide(current: Self.edited, disk: .undecodable(lossyText: Self.saved))
                == .conflict(diskText: Self.saved)
        )
    }

    @Test("Keep local edits may replace the undecodable content the user was shown")
    func keepLocalWritesOverResolvedUndecodableDisk() {
        let lossy = "caf\u{FFFD}"
        let resolved = ExternalFileSyncPolicy.saveDecision(
            lastDiskText: lossy,
            currentText: Self.edited,
            disk: .undecodable(lossyText: lossy),
            hasUnsavedChanges: true,
            keepingLocalEdits: true
        )
        #expect(resolved == .write)

        let changedAgain = ExternalFileSyncPolicy.saveDecision(
            lastDiskText: lossy,
            currentText: Self.edited,
            disk: .undecodable(lossyText: "other\u{FFFD}"),
            hasUnsavedChanges: true,
            keepingLocalEdits: true
        )
        #expect(changedAgain == .conflict(diskText: "other\u{FFFD}"))
    }

    // MARK: Byte-exact comparison

    @Test("Canonically equivalent text with different bytes counts as a disk change")
    func comparesBytesNotCanonicalEquivalence() {
        let nfc = "caf\u{00E9}"
        let nfd = "cafe\u{0301}"
        let unedited = ExternalFileSyncPolicy.saveDecision(
            lastDiskText: nfc,
            currentText: nfc,
            disk: .text(nfd),
            hasUnsavedChanges: true
        )
        #expect(unedited == .adoptDisk(nfd))

        let edited = ExternalFileSyncPolicy.saveDecision(
            lastDiskText: nfc,
            currentText: nfc + "!",
            disk: .text(nfd),
            hasUnsavedChanges: true
        )
        #expect(edited == .conflict(diskText: nfd))
    }

    // MARK: Classifying file bytes

    @Test("Classifies UTF-8 bytes as text")
    func decodesUTF8() {
        #expect(SaveDiskState.decoding(Data("# Title\n".utf8)) == .text("# Title\n"))
        #expect(SaveDiskState.decoding(Data()) == .text(""))
    }

    @Test("Classifies invalid UTF-8 as undecodable with a repaired rendering")
    func decodesInvalidUTF8AsUndecodable() {
        let latin1 = Data([0x63, 0x61, 0x66, 0xE9])
        #expect(SaveDiskState.decoding(latin1) == .undecodable(lossyText: "caf\u{FFFD}"))
    }

    // MARK: Existing watcher policy is untouched

    @Test("Watcher policy still reloads a clean editor")
    func watcherPolicyUnchanged() {
        #expect(
            ExternalFileSyncPolicy.evaluate(
                lastDiskText: Self.saved,
                currentText: Self.saved,
                incomingDiskText: Self.external
            ) == .reload(Self.external)
        )
    }
}
