import SwiftUI
import ShaleCore

struct DocumentSourceVersion: Hashable {
    let documentID: UUID
    let revision: UUID
}

@MainActor
@Observable
final class DocumentFind {
    private(set) var options = SourceSearch.Query("")
    var replacement = ""
    var literalReplacement = false
    private var result = SourceSearch.search("", for: .init(""))
    private var index = 0
    private var resultKey: SearchKey?
    @ObservationIgnored private var latest: (id: UUID, key: SearchKey)?
    @ObservationIgnored private var pending: Request?
    @ObservationIgnored private var scanning = false

    private struct SearchKey: Equatable {
        let version: DocumentSourceVersion
        let query: SourceSearch.Query
    }

    private struct Request {
        let id = UUID()
        let key: SearchKey
        let source: String
        let offset: Int
        let readyAt: ContinuousClock.Instant
        let isCurrent: () -> Bool
        let onResult: () -> Void
    }

    var query: String {
        get { options.text }
        set {
            options = .init(newValue, caseSensitive: options.caseSensitive, regularExpression: options.regularExpression)
        }
    }

    var caseSensitive: Bool {
        get { options.caseSensitive }
        set {
            options = .init(options.text, caseSensitive: newValue, regularExpression: options.regularExpression)
        }
    }

    var regularExpression: Bool {
        get { options.regularExpression }
        set {
            options = .init(options.text, caseSensitive: options.caseSensitive, regularExpression: newValue)
        }
    }

    var matchCount: Int { result.ranges.count }

    var range: NSRange? { result.ranges.indices.contains(index) ? result.ranges[index] : nil }

    func hasRequest(for version: DocumentSourceVersion) -> Bool {
        latest?.key == SearchKey(version: version, query: options)
    }

    func isCurrent(for version: DocumentSourceVersion) -> Bool {
        resultKey == SearchKey(version: version, query: options)
    }

    func canReplace(for version: DocumentSourceVersion) -> Bool {
        isCurrent(for: version) && result.canReplace
    }

    func status(for version: DocumentSourceVersion) -> String {
        guard isCurrent(for: version) else {
            return query.isEmpty ? "Enter text to find" : "Searching…"
        }
        return switch result.status {
        case .emptyQuery: "Enter text to find"
        case .invalidPattern: "Invalid regular expression"
        case .timedOut: "Search timed out"
        case .unsafeMatchRange: "Matches cannot be displayed at safe text boundaries"
        case .valid:
            if result.ranges.isEmpty { "No matches" }
            else if result.hasZeroWidthMatches { "\(index + 1) of \(result.ranges.count) · Zero-width matches cannot be replaced" }
            else { "\(index + 1) of \(result.ranges.count)" }
        }
    }

    func refresh(
        source: String, version: DocumentSourceVersion, startingAt offset: Int,
        isCurrent: @escaping () -> Bool, onResult: @escaping () -> Void
    ) {
        let query = options
        let request = Request(
            key: SearchKey(version: version, query: query),
            source: source, offset: offset,
            readyAt: .now + .milliseconds(query.text.isEmpty ? 0 : 120),
            isCurrent: isCurrent, onResult: onResult
        )
        resultKey = nil
        latest = (request.id, request.key)
        pending = request
        guard !scanning else { return }
        scanning = true
        Task { [weak self] in await self?.scanPendingRequests() }
    }

    func invalidate() {
        latest = nil
        pending = nil
        resultKey = nil
    }

    private func scanPendingRequests() async {
        defer { scanning = false }
        while let request = pending {
            if ContinuousClock.now < request.readyAt {
                try? await ContinuousClock().sleep(until: request.readyAt)
                continue
            }
            pending = nil
            let source = request.source
            let query = request.key.query
            let matches = await Task.detached(priority: .userInitiated) {
                SourceSearch.search(source, for: query)
            }.value
            guard latest?.id == request.id else { continue }
            latest = nil
            guard options == query, request.isCurrent() else { continue }
            result = matches
            index = matches.ranges.firstIndex(where: { $0.location >= request.offset }) ?? 0
            resultKey = request.key
            request.onResult()
        }
    }

    func move(by offset: Int, version: DocumentSourceVersion) {
        guard isCurrent(for: version) else { return }
        let count = result.ranges.count
        guard count > 0 else { return }
        index = (index + offset + count) % count
    }

    func edit(source: String, version: DocumentSourceVersion, all: Bool) -> SourceSearch.Edit? {
        guard canReplace(for: version), result.matchesSource(source) else { return nil }
        let mode: SourceSearch.ReplacementMode = literalReplacement ? .literal : .template
        return all ? result.replaceAll(with: replacement, mode: mode)
            : result.replaceMatch(at: index, with: replacement, mode: mode)
    }
}

struct DocumentFindForm: View {
    @Bindable var find: DocumentFind
    let version: DocumentSourceVersion
    let focusRequest: UUID
    let message: String?
    let move: (Int) -> Void
    let replace: (Bool) -> Void
    let close: () -> Void
    @FocusState private var queryFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Form {
            Section {
                TextField("Find in Markdown", text: $find.query, prompt: Text("Find in Markdown"))
                    .labelsHidden()
                    .focused($queryFocused)
                    .onSubmit { move(1) }
                    .accessibilityIdentifier("document-find-query")
                    .accessibilityLabel("Find in Markdown")
                    .accessibilityHint("Enter text to search the document and press Return for the next match")
                ShaleGlassContainer(spacing: 6) {
                    HStack {
                        Text(find.status(for: version))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .accessibilityIdentifier("document-find-status")
                            .accessibilityLabel("Search status")
                            .accessibilityValue(find.status(for: version))
                        // VoiceOver does not read a changing label by itself.
                        .onChange(of: find.status(for: version)) { _, status in
                            AccessibilityNotification.Announcement(status).post()
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 4) {
                            Button("Previous match", systemImage: "chevron.up") { move(-1) }
                                .keyboardShortcut("g", modifiers: [.command, .shift])
                                .disabled(!canMove)
                                .accessibilityIdentifier("document-find-previous")
                                .accessibilityHint("Jump to the previous match")
                                .help("Previous match")
                            Button("Next match", systemImage: "chevron.down") { move(1) }
                                .keyboardShortcut("g", modifiers: .command)
                                .disabled(!canMove)
                                .accessibilityIdentifier("document-find-next")
                                .accessibilityHint("Jump to the next match")
                                .help("Next match")
                            Button("Close Find", systemImage: "xmark", action: close)
                                .keyboardShortcut(.cancelAction)
                                .accessibilityIdentifier("document-find-close")
                                .accessibilityHint("Close the find panel")
                                .help("Close Find")
                        }
                        .labelStyle(.iconOnly)
                        // An explicit style keeps each button in the row separately tappable on iOS.
                        .buttonStyle(.bordered)
                        .padding(4)
                        .shaleGlassSurface(in: Capsule(), interactive: true)
                    }
                }
            }
            Section("Options") {
                Toggle("Match case", isOn: $find.caseSensitive)
                    .accessibilityIdentifier("document-find-case")
                    .accessibilityHint("Match uppercase and lowercase letters exactly")
                Toggle("Regex", isOn: $find.regularExpression)
                    .accessibilityIdentifier("document-find-regex")
                    .accessibilityHint("Interpret the find query as a regular expression")
            }
            Section {
                TextField("Replace with", text: $find.replacement, prompt: Text("Replace with"))
                    .labelsHidden()
                    .accessibilityIdentifier("document-find-replacement")
                    .accessibilityLabel("Replace with")
                    .accessibilityHint("Enter replacement text for matched results")
                if find.regularExpression {
                    Toggle("Literal replacement", isOn: $find.literalReplacement)
                        .accessibilityIdentifier("document-find-literal")
                        .accessibilityHint("Insert replacement text literally without expanding capture groups")
                }
                Button("Replace") { replace(false) }
                    .disabled(!find.canReplace(for: version))
                    .accessibilityIdentifier("document-find-replace")
                    .accessibilityHint("Replace the current match")
                Button("Replace All") { replace(true) }
                    .disabled(!find.canReplace(for: version))
                    .accessibilityIdentifier("document-find-replace-all")
                    .accessibilityHint("Replace every match in the document")
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("document-find-message")
                        .accessibilityLabel("Replacement result")
                        .accessibilityValue(message)
                }
            } header: {
                Text("Replacement")
            } footer: {
                if find.regularExpression {
                    Text("Use $1 and $2 for captured groups, or turn on Literal replacement to insert the text as typed.")
                }
            }
        }
        .formStyle(.grouped)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: find.regularExpression)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: message)
        .task(id: focusRequest) {
            await Task.yield()
            if !Task.isCancelled { queryFocused = true }
        }
    }

    private var canMove: Bool {
        find.isCurrent(for: version) && find.range != nil
    }
}
