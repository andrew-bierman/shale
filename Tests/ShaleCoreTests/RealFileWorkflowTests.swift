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

    @Test("S3 extended: Multi-step external reload, clean edit, atomic save, unchanged check, CRLF, and empty file")
    func s3ExtendedExternalReloadCRLFAndEmptyFile() throws {
        try withTempDirectory { dir in
            let fileURL = dir.appendingPathComponent("workflow.md")
            try Data("# Initial\n".utf8).write(to: fileURL, options: .atomic)

            var lastDiskText = try MarkdownDocument(utf8Data: try Data(contentsOf: fileURL)).text
            var currentText = lastDiskText

            // Step 1: External writer updates disk while local buffer is clean -> .reload
            let externalV2 = "# Initial\n\nExternal addition.\n"
            try Data(externalV2.utf8).write(to: fileURL, options: .atomic)
            let incomingV2 = try String(contentsOf: fileURL, encoding: .utf8)
            let reloadDecision = ExternalFileSyncPolicy.evaluate(
                lastDiskText: lastDiskText,
                currentText: currentText,
                incomingDiskText: incomingV2
            )
            #expect(reloadDecision == .reload(externalV2))

            // Apply reload, then perform clean local edit and atomic save
            lastDiskText = incomingV2
            currentText = incomingV2 + "Local edit.\n"
            let savedDoc = MarkdownDocument(text: currentText)
            try savedDoc.utf8Data.write(to: fileURL, options: .atomic)
            lastDiskText = savedDoc.text

            // Step 2: Unchanged disk -> .unchanged
            let rereadAfterSave = try String(contentsOf: fileURL, encoding: .utf8)
            let unchangedDecision = ExternalFileSyncPolicy.evaluate(
                lastDiskText: lastDiskText,
                currentText: currentText,
                incomingDiskText: rereadAfterSave
            )
            #expect(unchangedDecision == .unchanged)

            // Step 3: CRLF round-trip preserves \r\n bytes
            let crlfURL = dir.appendingPathComponent("crlf.md")
            let crlfSource = "# Title\r\n\r\nLine one\r\nLine two\r\n"
            try Data(crlfSource.utf8).write(to: crlfURL, options: .atomic)
            var crlfDoc = try MarkdownDocument(utf8Data: try Data(contentsOf: crlfURL))
            #expect(crlfDoc.text == crlfSource)
            crlfDoc.text += "Line three\r\n"
            try crlfDoc.utf8Data.write(to: crlfURL, options: .atomic)
            let crlfReloaded = try MarkdownDocument(utf8Data: try Data(contentsOf: crlfURL))
            #expect(crlfReloaded.text == crlfSource + "Line three\r\n")
            #expect(crlfReloaded.text.contains("\r\n"))

            // Step 4: Empty-file round-trip
            let emptyURL = dir.appendingPathComponent("empty.md")
            try Data().write(to: emptyURL, options: .atomic)
            var emptyDoc = try MarkdownDocument(utf8Data: try Data(contentsOf: emptyURL))
            #expect(emptyDoc.text.isEmpty)
            emptyDoc.text = "# Populated\n"
            try emptyDoc.utf8Data.write(to: emptyURL, options: .atomic)
            let populatedDoc = try MarkdownDocument(utf8Data: try Data(contentsOf: emptyURL))
            #expect(populatedDoc.text == "# Populated\n")
        }
    }

    @Test("S5 extended: Corrupt JSON error, unknown-key forward compatibility, and window/view settings round-trip")
    func s5ExtendedConfigErrorUnknownKeysAndWindowViewSettings() throws {
        try withTempDirectory { dir in
            // Corrupt JSON throws DecodingError
            let corruptURL = dir.appendingPathComponent("corrupt-config.json")
            try Data("{invalid json".utf8).write(to: corruptURL, options: .atomic)
            let corruptData = try Data(contentsOf: corruptURL)
            #expect(throws: DecodingError.self) {
                _ = try ShaleConfig.decode(corruptData)
            }

            // Unknown keys are ignored for forward compatibility
            let forwardURL = dir.appendingPathComponent("forward-config.json")
            let forwardJSON = """
            {
              "futureExperimentalToggle": true,
              "unknownNested": { "version": 99 },
              "theme": "Nord"
            }
            """
            try Data(forwardJSON.utf8).write(to: forwardURL, options: .atomic)
            let forwardConfig = try ShaleConfig.decode(try Data(contentsOf: forwardURL))
            #expect(forwardConfig.theme == "Nord")
            #expect(forwardConfig.defaultViewMode == "Inline")

            // Full round-trip of window/view settings
            let roundTripURL = dir.appendingPathComponent("window-view-config.json")
            var custom = ShaleConfig()
            custom.hideTitleBar = true
            custom.floatByDefault = true
            custom.titleBarStyle = TitleBarStyle.frosted.rawValue
            custom.windowTransparency = 0.25
            custom.showOutlineByDefault = false
            custom.repairStreamingMarkdown = false

            try custom.encodedJSON().write(to: roundTripURL, options: .atomic)
            let decoded = try ShaleConfig.decode(try Data(contentsOf: roundTripURL))
            #expect(decoded == custom)
            #expect(decoded.hideTitleBar == true)
            #expect(decoded.floatByDefault == true)
            #expect(decoded.titleBarStyle == TitleBarStyle.frosted.rawValue)
            #expect(decoded.windowTransparency == 0.25)
            #expect(decoded.showOutlineByDefault == false)
            #expect(decoded.repairStreamingMarkdown == false)
        }
    }

    @Test("S6: Multi-level heading parsing, outline navigation resolution, and section/code folding round-trip")
    func s6OutlineNavigationAndFoldingRoundTrip() throws {
        try withTempDirectory { dir in
            let fileURL = dir.appendingPathComponent("outline-folding.md")
            let markdown = """
            # Root Document

            Intro text.

            ## Section Alpha

            ```swift
            # Comment inside fence must be ignored
            let value = 42
            ```

            ### Subsection Beta

            Details in subsection.
            """
            try Data(markdown.utf8).write(to: fileURL, options: .atomic)

            let document = try MarkdownDocument(utf8Data: try Data(contentsOf: fileURL))
            let headings = OutlineParser.parse(document.text)
            #expect(headings.map(\.level) == [1, 2, 3])
            #expect(headings.map(\.title) == ["Root Document", "Section Alpha", "Subsection Beta"])
            #expect(headings.map(\.slug) == ["root-document", "section-alpha", "subsection-beta"])

            // Outline navigation delivery across preview and editor panes
            let sourceV1 = OutlineNavigation.SourceVersion(documentID: document.identity, revision: 1)
            var nav = OutlineNavigation()
            let targetHeading = headings[2]
            nav.activate(targetHeading, in: sourceV1)
            let token = try #require(nav.request?.token)

            let previewTarget = nav.consume(token, in: .preview, source: sourceV1, markdown: document.text)
            let editorTarget = nav.consume(token, in: .editor, source: sourceV1, markdown: document.text)
            #expect(previewTarget?.heading == targetHeading)
            #expect(editorTarget?.heading == targetHeading)
            #expect(previewTarget?.sourceRange == editorTarget?.sourceRange)
            #expect(nav.consume(token, in: .preview, source: sourceV1, markdown: document.text) == nil)

            let directResolved = OutlineParser.resolve(
                lineNumber: targetHeading.lineNumber,
                slug: targetHeading.slug,
                in: document.text
            )
            #expect(directResolved == previewTarget)

            // Folding regions and innermost code fence preference
            let regions = EditorFolding.regions(in: document.text)
            #expect(regions.count == 4)
            #expect(regions.contains { $0.kind == .heading(level: 1) && $0.startLine == 1 })
            #expect(regions.contains { $0.kind == .heading(level: 2) && $0.startLine == 5 })
            #expect(regions.contains { $0.kind == .codeFence(language: "swift") && $0.startLine == 7 })
            #expect(regions.contains { $0.kind == .heading(level: 3) && $0.startLine == 12 })

            let codeOffset = (document.text as NSString).range(of: "let value = 42").location
            let innermost = EditorFolding.region(containing: codeOffset, in: document.text)
            #expect(innermost?.kind == .codeFence(language: "swift"))
            #expect(innermost?.startLine == 7)

            // Source mutation invalidates stale navigation and updates fold regions after disk round-trip
            let updatedText = document.text + "\n\n## Section Gamma\n\nMore text.\n"
            try MarkdownDocument(text: updatedText).utf8Data.write(to: fileURL, options: .atomic)
            let reloadedText = try String(contentsOf: fileURL, encoding: .utf8)

            let sourceV2 = OutlineNavigation.SourceVersion(documentID: document.identity, revision: 2)
            nav.activate(targetHeading, in: sourceV1)
            nav.sourceDidChange(to: sourceV2)
            #expect(nav.request == nil)

            let updatedRegions = EditorFolding.regions(in: reloadedText)
            #expect(updatedRegions.count == 5)
            #expect(updatedRegions.last?.kind == .heading(level: 2))
        }
    }

    @Test("S7 extended: Streaming repair of display math, emphasis, code spans, and links on disk without corrupting earlier segments")
    func s7ExtendedStreamingRepairKindsOnDisk() throws {
        let appends: [(suffix: String, expectedTail: String)] = [
            ("\n\n$$\nE = mc^2", "\n$$\nE = mc^2\n$$"),
            ("\n\n$$x^2 + y^2", "\n\n$$x^2 + y^2\n$$"),
            ("\n\nStreaming **bold and *italic", "Streaming **bold and *italic***"),
            ("\n\nStrike ~~pending", "Strike ~~pending~~"),
            ("\n\nRun `swift test", "Run `swift test`"),
            ("\n\nRead [Shale docs](https://example.com/docs", "Read [Shale docs](https://example.com/docs)")
        ]

        for (index, testCase) in appends.enumerated() {
            try withTempDirectory { dir in
                let fileURL = dir.appendingPathComponent("stream-\(index).md")
                try Data(Self.fixtureMarkdown.utf8).write(to: fileURL, options: .atomic)

                let handle = try FileHandle(forWritingTo: fileURL)
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(testCase.suffix.utf8))
                try handle.close()

                let diskText = try String(contentsOf: fileURL, encoding: .utf8)
                let repaired = MarkdownStreamRepair.repair(diskText)
                #expect(repaired.hasSuffix(testCase.expectedTail))

                let headings = OutlineParser.parse(repaired)
                let sections = PreviewSegmenter.sections(markdown: repaired, headings: headings)
                #expect(sections.count == 1)

                let segments = sections[0].segments
                let markdownContent = segments.compactMap { segment -> String? in
                    if case .markdown(let text) = segment { return text }
                    return nil
                }.joined(separator: "\n")
                #expect(markdownContent.contains("| Feature | Status |"))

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

    @Test("S8: Quick Look pipeline parses and highlights docs/fixtures/e2e-fixture.md")
    func s8QuickLookFixturePipeline() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureURL = repoRoot.appendingPathComponent("docs/fixtures/e2e-fixture.md")
        let diskData = try Data(contentsOf: fixtureURL)
        let document = try MarkdownDocument(utf8Data: diskData)

        let headings = OutlineParser.parse(document.text)
        #expect(headings.map(\.title) == [
            "Shale E2E Fixture",
            "Feature Matrix",
            "Code Sample",
            "Checklist",
            "Callout",
            "Diagram"
        ])

        let sections = PreviewSegmenter.sections(markdown: document.text, headings: headings)
        #expect(sections.count == 6)

        let allSegments = sections.flatMap(\.segments)
        let markdownBlocks = allSegments.compactMap { segment -> String? in
            if case .markdown(let text) = segment { return text }
            return nil
        }
        let joinedMarkdown = markdownBlocks.joined(separator: "\n")
        #expect(joinedMarkdown.contains("| Surface | Capability | Status |"))
        #expect(joinedMarkdown.contains("```swift"))

        let taskRows = allSegments.compactMap { segment -> [PreviewTaskRow]? in
            if case .taskList(let rows) = segment { return rows }
            return nil
        }.flatMap { $0 }
        #expect(taskRows.count == 2)
        #expect(taskRows.map(\.isChecked) == [false, true])

        let alerts = allSegments.compactMap { segment -> GitHubAlert? in
            if case .alert(let alert) = segment { return alert }
            return nil
        }
        #expect(alerts.count == 1)
        #expect(alerts.first?.kind == .note)

        let mermaidBodies = allSegments.compactMap { segment -> String? in
            if case .mermaid(let body, _) = segment { return body }
            return nil
        }
        #expect(mermaidBodies.count == 1)
        #expect(mermaidBodies.first?.contains("flowchart LR") == true)

        let swiftCode = """
        struct ShaleFixture {
            let title: String = "Shale E2E Fixture"

            func summary() -> String {
                "\\(title) ready"
            }
        }
        """
        let highlighter = CodeFenceHighlighter()
        let light = await highlighter.highlight(swiftCode, fenceTag: "swift", appearance: .light)
        let dark = await highlighter.highlight(swiftCode, fenceTag: "swift", appearance: .dark)
        #if os(macOS)
        #expect(light.styledText != nil)
        #expect(dark.styledText != nil)
        #expect(light.styledText != dark.styledText)
        #endif
    }
}
