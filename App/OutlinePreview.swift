import SwiftUI
import ShaleCore
import Textual

struct OutlinePreview: View {
    let markdown: String
    let headings: [OutlineHeading]
    let token: UUID?
    var fontSize: CGFloat = 15
    var previewStyle: PreviewStylePreset = .gitHub
    var contentPadding: CGFloat = 24
    var maxReadingWidth: CGFloat?
    let toggleTask: (Int) -> Void
    let reveal: (UUID, (String) -> Bool) -> Void

    var body: some View {
        let sections = splitRawSections(markdown: markdown, headings: headings)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    alertCards
                    taskButtons
                    ForEach(sections) { section in
                        styledMarkdown(section.markdown)
                            .id(section.anchorID)
                    }
                }
                .padding(contentPadding)
                .frame(maxWidth: maxReadingWidth ?? .infinity, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .task(id: token) {
                guard let token else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                reveal(token) { headingID in
                    guard headings.contains(where: { $0.id == headingID }) else { return false }
                    proxy.scrollTo(headingID, anchor: .top)
                    return true
                }
            }
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func styledMarkdown(_ source: String) -> some View {
        if previewStyle == .gitHub {
            StructuredText(markdown: source, syntaxExtensions: [.math])
                .textual.structuredTextStyle(.gitHub)
                .textual.textSelection(.enabled)
                .font(.system(size: fontSize))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            StructuredText(markdown: source, syntaxExtensions: [.math])
                .textual.structuredTextStyle(.default)
                .textual.textSelection(.enabled)
                .font(.system(size: fontSize))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var alertCards: some View {
        ForEach(AlertParser.parse(markdown)) { alert in
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: alert.kind.systemImageName)
                VStack(alignment: .leading, spacing: 4) {
                    Text(alert.kind.displayTitle)
                        .font(.headline)
                    Text(alert.body)
                        .font(.subheadline)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var taskButtons: some View {
        let tasks = TaskListEditor.parse(markdown)
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Tasks")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(tasks) { task in
                    Button {
                        toggleTask(task.index)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: task.isChecked ? "checkmark.square.fill" : "square")
                            Text(task.text)
                                .strikethrough(task.isChecked)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 6)
        }
    }

    private struct RawSection: Identifiable {
        let id: String
        let anchorID: String
        let markdown: String
    }

    private func splitRawSections(markdown: String, headings: [OutlineHeading]) -> [RawSection] {
        guard !headings.isEmpty else {
            return [RawSection(id: "root", anchorID: "root", markdown: markdown)]
        }
        let lines = markdown.components(separatedBy: "\n")
        let sorted = headings.sorted { $0.lineNumber < $1.lineNumber }
        var result: [RawSection] = []

        let firstLine = max(0, min(sorted[0].lineNumber - 1, lines.count))
        if firstLine > 0 {
            let preamble = lines[0..<firstLine].joined(separator: "\n")
            if !preamble.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(RawSection(id: "preamble", anchorID: "preamble", markdown: preamble))
            }
        }

        for idx in sorted.indices {
            let start = max(0, min(sorted[idx].lineNumber - 1, lines.count))
            let end = idx + 1 < sorted.count
                ? max(start, min(sorted[idx + 1].lineNumber - 1, lines.count))
                : lines.count
            let slice = lines[start..<end].joined(separator: "\n")
            result.append(RawSection(id: sorted[idx].id, anchorID: sorted[idx].id, markdown: slice))
        }
        return result
    }
}
