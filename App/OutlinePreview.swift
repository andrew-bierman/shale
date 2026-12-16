import SwiftUI
import ShaleCore

struct OutlinePreview: View {
    let markdown: String
    let headings: [OutlineHeading]
    let token: UUID?
    var contentPadding: CGFloat = 24
    var maxReadingWidth: CGFloat?
    let toggleTask: (Int) -> Void
    let reveal: (UUID, (String) -> Bool) -> Void

    var body: some View {
        let sections = OutlinePreviewContent.sections(in: markdown, headings: headings)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    alertCards
                    taskButtons
                    ForEach(sections) { section in
                        if let heading = section.heading {
                            renderedText(section.title)
                                .font(heading.level == 1 ? .title : .headline)
                                .accessibilityAddTraits(.isHeader)
                                .id(heading.id)
                        }
                        if !section.body.characters.isEmpty {
                            renderedText(section.body)
                        }
                    }
                }
                .padding(contentPadding)
                .frame(maxWidth: maxReadingWidth ?? .infinity, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .textSelection(.enabled)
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private func renderedText(_ text: AttributedString) -> some View {
        Text(text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
