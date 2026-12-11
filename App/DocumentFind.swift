import SwiftUI
import VellumCore

@MainActor
@Observable
final class DocumentFind {
    var query = ""
    var caseSensitive = false
    var regularExpression = false
    var replacement = ""
    var literalReplacement = false
    private(set) var result = SourceSearch.search("", for: .init(""))
    private(set) var index = 0
    private var searchedQuery = SourceSearch.Query("")

    var options: SourceSearch.Query {
        .init(query, caseSensitive: caseSensitive, regularExpression: regularExpression)
    }

    var range: NSRange? { result.ranges.indices.contains(index) ? result.ranges[index] : nil }

    var status: String {
        switch result.status {
        case .emptyQuery: "Enter text to find"
        case .invalidPattern: "Invalid regular expression"
        case .unsafeMatchRange: "Matches cannot be displayed at safe text boundaries"
        case .valid:
            if result.ranges.isEmpty { "No matches" }
            else if result.hasZeroWidthMatches { "\(index + 1) of \(result.ranges.count) · Zero-width matches cannot be replaced" }
            else { "\(index + 1) of \(result.ranges.count)" }
        }
    }

    func refresh(source: String, startingAt offset: Int = 0) {
        searchedQuery = options
        result = SourceSearch.search(source, for: searchedQuery)
        index = result.ranges.firstIndex(where: { $0.location >= offset }) ?? 0
    }

    func move(by offset: Int) {
        let count = result.ranges.count
        guard count > 0 else { return }
        index = (index + offset + count) % count
    }

    func edit(source: String, all: Bool) -> SourceSearch.Edit? {
        guard searchedQuery == options, result.matchesSource(source) else { return nil }
        let mode: SourceSearch.ReplacementMode = literalReplacement ? .literal : .template
        return all ? result.replaceAll(with: replacement, mode: mode)
            : result.replaceMatch(at: index, with: replacement, mode: mode)
    }
}

struct DocumentFindBar: View {
    @Bindable var find: DocumentFind
    let focusRequest: UUID
    let move: (Int) -> Void
    let replace: (Bool) -> Void
    let close: () -> Void
    @FocusState private var queryFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Find in Markdown", text: $find.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($queryFocused)
                    .onSubmit { move(1) }
                    .accessibilityIdentifier("document-find-query")
                Button("Previous match", systemImage: "chevron.up") { move(-1) }
                    .labelStyle(.iconOnly)
                    .disabled(find.range == nil)
                Button("Next match", systemImage: "chevron.down") { move(1) }
                    .labelStyle(.iconOnly)
                    .disabled(find.range == nil)
                Button("Close Find", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .keyboardShortcut(.cancelAction)
            }
            HStack {
                Toggle("Match case", isOn: $find.caseSensitive)
                Toggle("Regex", isOn: $find.regularExpression)
            }
            .toggleStyle(.button)
            Text(find.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("document-find-status")
            DisclosureGroup("Replacement") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Replace with", text: $find.replacement)
                        .textFieldStyle(.roundedBorder)
                    if find.regularExpression {
                        Toggle("Literal replacement", isOn: $find.literalReplacement)
                        Text("Use $1 and $2 for captured groups, or turn on Literal replacement to insert the text as typed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Replace") { replace(false) }
                        Button("Replace All") { replace(true) }
                    }
                    .disabled(!find.result.canReplace)
                }
                .padding(.top, 6)
            }
        }
        .padding(10)
        .buttonStyle(.bordered)
        .task(id: focusRequest) {
            await Task.yield()
            if !Task.isCancelled { queryFocused = true }
        }
    }
}
