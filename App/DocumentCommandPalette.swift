import SwiftUI
import ShaleCore

enum DocumentCommand: Hashable, Identifiable {
    case mode(ShaleViewMode)
    case heading(OutlineHeading, DocumentSourceVersion)
    case focusEditor
    case find
    case toggleFloating
    case openSettings

    var id: Self { self }

    var title: String {
        switch self {
        case .mode(.preview): "Preview Only"
        case .mode(.inline): "Inline Editor"
        case .mode(.edit): "Edit Only"
        case .mode(.split): "Split View"
        case .heading(let heading, _): heading.title
        case .focusEditor: "Focus Editor"
        case .find: "Find & Replace"
        case .toggleFloating: "Toggle Float Above Windows"
        case .openSettings: "Settings…"
        }
    }

    var subtitle: String? {
        guard case .heading(let heading, _) = self else { return nil }
        return "Heading · Line \(heading.lineNumber)"
    }
}

struct DocumentCommandPalette: View {
    let headings: [OutlineHeading]
    let sourceVersion: DocumentSourceVersion
    let choose: (DocumentCommand) -> Void
    let dismiss: () -> Void
    @State private var query = ""
    @State private var selected: DocumentCommand?
    @FocusState private var queryFocused: Bool

    private var commands: [DocumentCommand] {
        var base: [DocumentCommand] = ShaleViewMode.allCases.map(DocumentCommand.mode)
            + [.focusEditor, .find, .openSettings]
        #if os(macOS)
        base.append(.toggleFloating)
        #endif
        let all = base + headings.map { .heading($0, sourceVersion) }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return all }
        return all.filter {
            $0.title.localizedStandardContains(search)
                || $0.subtitle?.localizedStandardContains(search) == true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Command Palette").font(.headline)
                Spacer()
                Button("Done", action: dismiss)
                    .keyboardShortcut(.cancelAction)
            }
            TextField("Search commands", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($queryFocused)
                .accessibilityIdentifier("command-palette-query")
                .onSubmit {
                    if let command = selected, commands.contains(command) { choose(command) }
                }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.downArrow) { move(1); return .handled }
            if commands.isEmpty {
                ContentUnavailableView("No commands", systemImage: "magnifyingglass")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(commands) { command in
                                Button { choose(command) } label: {
                                    VStack(alignment: .leading) {
                                        Text(command.title)
                                        if let subtitle = command.subtitle {
                                            Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(9)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .background(
                                        selected == command ? Color.accentColor.opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected == command ? .isSelected : [])
                                .id(command)
                            }
                        }
                    }
                    .onChange(of: selected) {
                        if let selected { proxy.scrollTo(selected) }
                    }
                }
            }
        }
        .padding(16)
        .frame(idealWidth: 450, idealHeight: 380)
        .onChange(of: commands, initial: true) { _, matches in
            if case .heading(_, let version)? = selected, version != sourceVersion {
                selected = nil
            } else if selected.map(matches.contains) != true {
                selected = matches.first
            }
        }
        .task {
            await Task.yield()
            if !Task.isCancelled { queryFocused = true }
        }
    }

    private func move(_ offset: Int) {
        let choices = commands
        guard !choices.isEmpty else { return }
        let index = selected.flatMap { choices.firstIndex(of: $0) } ?? (offset > 0 ? -1 : 0)
        selected = choices[(index + offset + choices.count) % choices.count]
    }
}
