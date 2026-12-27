import SwiftUI
import ShaleCore

enum DocumentCommand: Hashable, Identifiable {
    case mode(ShaleViewMode)
    case heading(OutlineHeading, DocumentSourceVersion)
    case focusEditor
    case find
    case toggleFloating
    case openSettings
    case printDocument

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
        case .printDocument: "Print…"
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
            + [.focusEditor, .find, .printDocument, .openSettings]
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
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    #if os(macOS)
                    // macOS sheets only show confirm/cancel toolbar items, so the field is a list row.
                    Section { queryField }
                    #endif
                    Section {
                        if commands.isEmpty {
                            ContentUnavailableView("No commands", systemImage: "magnifyingglass")
                        } else {
                            ForEach(commands) { command in row(command) }
                        }
                    }
                }
                .onChange(of: selected) {
                    if let selected { proxy.scrollTo(selected) }
                }
            }
            .navigationTitle("Command Palette")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                // In the navigation bar the field cannot be recycled, so it keeps focus as results scroll.
                #if compiler(>=6.4)
                if #available(iOS 27.1, *) {
                    ToolbarItem(placement: .principal) {
                        queryField.frame(minWidth: 160, idealWidth: 260, maxWidth: 400)
                    }
                    .axisBehavior(.horizontalOnly)
                } else {
                    ToolbarItem(placement: .principal) {
                        queryField.frame(minWidth: 160, idealWidth: 260, maxWidth: 400)
                    }
                }
                #else
                ToolbarItem(placement: .principal) {
                    queryField.frame(minWidth: 160, idealWidth: 260, maxWidth: 400)
                }
                #endif
                #endif
                #if os(iOS) && compiler(>=6.4)
                if #available(iOS 27.1, *) {
                    ToolbarItem(placement: Self.donePlacement) {
                        Button("Done", systemImage: "checkmark", action: dismiss)
                            .keyboardShortcut(.cancelAction)
                    }
                } else {
                    ToolbarItem(placement: Self.donePlacement) {
                        Button("Done", action: dismiss)
                            .keyboardShortcut(.cancelAction)
                    }
                }
                #else
                ToolbarItem(placement: Self.donePlacement) {
                    Button("Done", action: dismiss)
                        .keyboardShortcut(.cancelAction)
                }
                #endif
            }
            #if os(iOS)
            .disablingVerticalToolbar()
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 450, idealWidth: 450, minHeight: 380, idealHeight: 380)
        #endif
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

    /// A macOS confirmation action would claim Return, which has to run the selected command.
    private static var donePlacement: ToolbarItemPlacement {
        #if os(macOS)
        .cancellationAction
        #else
        .confirmationAction
        #endif
    }

    private var queryField: some View {
        TextField("Search commands", text: $query, prompt: Text("Search commands"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .focused($queryFocused)
            .accessibilityIdentifier("command-palette-query")
            .onSubmit {
                if let command = selected, commands.contains(command) { choose(command) }
            }
            .onKeyPress(.upArrow) { move(-1); return .handled }
            .onKeyPress(.downArrow) { move(1); return .handled }
    }

    private func row(_ command: DocumentCommand) -> some View {
        Button { choose(command) } label: {
            VStack(alignment: .leading) {
                Text(command.title)
                if let subtitle = command.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(selected == command ? Color.accentColor.opacity(0.16) : nil)
        .accessibilityAddTraits(selected == command ? .isSelected : [])
        .id(command)
    }

    private func move(_ offset: Int) {
        let choices = commands
        guard !choices.isEmpty else { return }
        let index = selected.flatMap { choices.firstIndex(of: $0) } ?? (offset > 0 ? -1 : 0)
        selected = choices[(index + offset + choices.count) % choices.count]
    }
}
