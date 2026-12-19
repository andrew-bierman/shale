import Foundation
import Testing
@testable import ShaleCore

@Suite("Real-File E2E Workflows")
struct RealFileWorkflowTests {
    private static let fixtureMarkdown = """
    # Shale Fixture

    | Feature | Status |
    | --- | --- |
    | Preview | Ready |

    ```swift
    let fixture = true
    ```

    - [ ] Verify checkbox

    > [!NOTE]
    > Real-file fixture alert body.

    ```mermaid
    flowchart TD
        A[Disk] --> B[Preview]
    ```
    """

    private func withTempDirectory(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("shale-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    @Test("S1: Load real Markdown fixture from disk and segment outline, table, code, task, alert, and mermaid")
    func s1LoadAndSegmentFixtureFromDisk() throws {
        try withTempDirectory { dir in
            let fileURL = dir.appendingPathComponent("fixture.md")
            try Data(Self.fixtureMarkdown.utf8).write(to: fileURL, options: .atomic)

            let diskData = try Data(contentsOf: fileURL)
            let document = try MarkdownDocument(utf8Data: diskData)
            let headings = OutlineParser.parse(document.text)

            #expect(headings.count == 1)
            #expect(headings.first?.title == "Shale Fixture")

            let sections = PreviewSegmenter.sections(markdown: document.text, headings: headings)
            #expect(sections.count == 1)

            let segments = sections[0].segments
            let markdownContent = segments.compactMap { segment -> String? in
                if case .markdown(let text) = segment { return text }
                return nil
            }.joined(separator: "\n")

            #expect(markdownContent.contains("| Feature | Status |"))
            #expect(markdownContent.contains("```swift"))

            let taskRows = segments.compactMap { segment -> [PreviewTaskRow]? in
                if case .taskList(let rows) = segment { return rows }
                return nil
            }.flatMap { $0 }

            #expect(taskRows.count == 1)
            #expect(taskRows.first?.isChecked == false)
            #expect(taskRows.first?.text == "Verify checkbox")

            let alerts = segments.compactMap { segment -> GitHubAlert? in
                if case .alert(let alert) = segment { return alert }
                return nil
            }

            #expect(alerts.count == 1)
            #expect(alerts.first?.kind == .note)

            let mermaidBodies = segments.compactMap { segment -> String? in
                if case .mermaid(let body, _) = segment { return body }
                return nil
            }

            #expect(mermaidBodies.count == 1)
            #expect(mermaidBodies.first?.contains("flowchart TD") == true)
        }
    }

    @Test("S3: Atomic save persistence and external disk reload vs conflict detection")
    func s3AtomicSaveAndExternalSyncPolicy() throws {
        try withTempDirectory { dir in
            let fileURL = dir.appendingPathComponent("fixture.md")
            try Data(Self.fixtureMarkdown.utf8).write(to: fileURL, options: .atomic)

            var document = try MarkdownDocument(utf8Data: try Data(contentsOf: fileURL))
            document.text += "\n\n## Added by E2E\n"
            try document.utf8Data.write(to: fileURL, options: .atomic)

            let persisted = try MarkdownDocument(utf8Data: try Data(contentsOf: fileURL))
            #expect(persisted.text == document.text)
            #expect(persisted.text.contains("## Added by E2E"))

            let lastDiskText = persisted.text
            let externalText = lastDiskText + "\n## External change\n"
            try Data(externalText.utf8).write(to: fileURL, options: .atomic)
            let incomingDiskText = try String(contentsOf: fileURL, encoding: .utf8)

            let cleanDecision = ExternalFileSyncPolicy.evaluate(
                lastDiskText: lastDiskText,
                currentText: lastDiskText,
                incomingDiskText: incomingDiskText
            )
            #expect(cleanDecision == .reload(incomingDiskText))

            let dirtyLocalText = lastDiskText + "\nUnsaved local edit\n"
            let dirtyDecision = ExternalFileSyncPolicy.evaluate(
                lastDiskText: lastDiskText,
                currentText: dirtyLocalText,
                incomingDiskText: incomingDiskText
            )
            #expect(dirtyDecision == .conflict(diskText: incomingDiskText))
        }
    }

    @Test("S4: Toggle task checkbox on real Markdown file and persist to disk")
    func s4ToggleTaskCheckboxOnDisk() throws {
        try withTempDirectory { dir in
            let fileURL = dir.appendingPathComponent("fixture.md")
            try Data(Self.fixtureMarkdown.utf8).write(to: fileURL, options: .atomic)

            let initialText = try String(contentsOf: fileURL, encoding: .utf8)
            let toggledText = TaskListEditor.toggleTask(in: initialText, at: 0)
            let updatedDocument = MarkdownDocument(text: toggledText)
            try updatedDocument.utf8Data.write(to: fileURL, options: .atomic)

            let rereadText = try String(contentsOf: fileURL, encoding: .utf8)
            #expect(rereadText.contains("- [x] Verify checkbox"))

            let tasks = TaskListEditor.parse(rereadText)
            #expect(tasks.count == 1)
            #expect(tasks.first?.isChecked == true)
        }
    }

    @Test("S5: Decode partial config.json with defaults and round-trip mutated config to disk")
    func s5ConfigDecodeDefaultsAndRoundTrip() throws {
        try withTempDirectory { dir in
            let configURL = dir.appendingPathComponent("config.json")
            let partialJSON = #"{"defaultViewMode":"Split"}"#
            try Data(partialJSON.utf8).write(to: configURL, options: .atomic)

            var config = try ShaleConfig.decode(try Data(contentsOf: configURL))
            #expect(config.defaultViewMode == "Split")
            #expect(config.theme == "System")
            #expect(config.previewStyle == "GitHub")

            config.theme = "Catppuccin"
            config.fontSize = 17
            try config.encodedJSON().write(to: configURL, options: .atomic)

            let reloaded = try ShaleConfig.decode(try Data(contentsOf: configURL))
            #expect(reloaded == config)
            #expect(reloaded.theme == "Catppuccin")
            #expect(reloaded.fontSize == 17)
        }
    }

    @Test("S7: Repair unclosed streaming code fence appended on disk without breaking earlier segments")
    func s7StreamingRepairPreservesEarlierSegments() throws {
        try withTempDirectory { dir in
            let fileURL = dir.appendingPathComponent("fixture.md")
            try Data(Self.fixtureMarkdown.utf8).write(to: fileURL, options: .atomic)

            let streamedAppend = "\n\n```swift\nlet streaming = true"
            let handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(streamedAppend.utf8))
            try handle.close()

            let diskText = try String(contentsOf: fileURL, encoding: .utf8)
            let repaired = MarkdownStreamRepair.repair(diskText)

            #expect(repaired.hasSuffix("\n```"))
            #expect(repaired.contains("let streaming = true\n```"))

            let headings = OutlineParser.parse(repaired)
            let sections = PreviewSegmenter.sections(markdown: repaired, headings: headings)
            #expect(sections.count == 1)

            let segments = sections[0].segments
            let markdownContent = segments.compactMap { segment -> String? in
                if case .markdown(let text) = segment { return text }
                return nil
            }.joined(separator: "\n")

            #expect(markdownContent.contains("| Feature | Status |"))

            let taskRows = segments.compactMap { segment -> [PreviewTaskRow]? in
                if case .taskList(let rows) = segment { return rows }
                return nil
            }.flatMap { $0 }
            #expect(taskRows.count == 1)
            #expect(taskRows.first?.text == "Verify checkbox")

            let alerts = segments.compactMap { segment -> GitHubAlert? in
                if case .alert(let alert) = segment { return alert }
                return nil
            }
            #expect(alerts.count == 1)
            #expect(alerts.first?.kind == .note)

            let mermaidBodies = segments.compactMap { segment -> String? in
                if case .mermaid(let body, _) = segment { return body }
                return nil
            }
            #expect(mermaidBodies.count == 1)
            #expect(mermaidBodies.first?.contains("flowchart TD") == true)
        }
    }
}
