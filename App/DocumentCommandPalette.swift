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

enum DocumentEditingCommand: Hashable, CaseIterable, Identifiable {
    case indentList
    case outdentList
    case toggleTask
    case toggleListType
    case moveListItemUp
    case moveListItemDown
    case renumberList
    case insertTable
    case insertTableRowBelow
    case insertTableRowAbove
    case insertTableColumn
    case deleteTableRow
    case deleteTableColumn
    case alignTableColumnLeft
    case alignTableColumnCenter
    case alignTableColumnRight
    case formatTable
    case moveTableRowUp
    case moveTableRowDown
    case insertCallout(AlertKind)

    static let allCases: [DocumentEditingCommand] = [
        .indentList,
        .outdentList,
        .toggleTask,
        .toggleListType,
        .moveListItemUp,
        .moveListItemDown,
        .renumberList,
        .insertTable,
        .insertTableRowBelow,
        .insertTableRowAbove,
        .insertTableColumn,
        .deleteTableRow,
        .deleteTableColumn,
        .alignTableColumnLeft,
        .alignTableColumnCenter,
        .alignTableColumnRight,
        .formatTable,
        .moveTableRowUp,
        .moveTableRowDown,
    ] + AlertKind.allCases.map(Self.insertCallout)

    var id: Self { self }

    var title: String {
        switch self {
        case .indentList: "Indent List Item"
        case .outdentList: "Outdent List Item"
        case .toggleTask: "Toggle Task Checkbox"
        case .toggleListType: "Toggle Bullet / Numbered List"
        case .moveListItemUp: "Move List Item Up"
        case .moveListItemDown: "Move List Item Down"
        case .renumberList: "Renumber Ordered List"
        case .insertTable: "Insert Table"
        case .insertTableRowBelow: "Insert Table Row Below"
        case .insertTableRowAbove: "Insert Table Row Above"
        case .insertTableColumn: "Insert Table Column"
        case .deleteTableRow: "Delete Table Row"
        case .deleteTableColumn: "Delete Table Column"
        case .alignTableColumnLeft: "Align Table Column Left"
        case .alignTableColumnCenter: "Align Table Column Center"
        case .alignTableColumnRight: "Align Table Column Right"
        case .formatTable: "Format Table"
        case .moveTableRowUp: "Move Table Row Up"
        case .moveTableRowDown: "Move Table Row Down"
        case .insertCallout(let kind): "Insert \(kind.rawValue.capitalized) Callout"
        }
    }

    var subtitle: String {
        switch self {
        case .indentList, .outdentList, .toggleTask, .toggleListType, .moveListItemUp, .moveListItemDown, .renumberList:
            return "Editor · List"
        case .insertTable, .insertTableRowBelow, .insertTableRowAbove, .insertTableColumn, .deleteTableRow,
             .deleteTableColumn, .alignTableColumnLeft, .alignTableColumnCenter, .alignTableColumnRight,
             .formatTable, .moveTableRowUp, .moveTableRowDown:
            return "Editor · Table"
        case .insertCallout:
            return "Editor · Callout"
        }
    }

    func edit(in source: String, selection: NSRange) -> MarkdownEdit? {
        switch self {
        case .indentList:
            MarkdownWritingTools.indentList(in: source, selection: selection)
        case .outdentList:
            MarkdownWritingTools.outdentList(in: source, selection: selection)
        case .toggleTask:
            MarkdownWritingTools.toggleTask(in: source, selection: selection)
        case .toggleListType:
            MarkdownWritingTools.toggleListType(in: source, selection: selection)
        case .moveListItemUp:
            MarkdownWritingTools.moveListItem(in: source, selection: selection, direction: -1)
        case .moveListItemDown:
            MarkdownWritingTools.moveListItem(in: source, selection: selection, direction: 1)
        case .renumberList:
            MarkdownWritingTools.renumberListAtSelection(in: source, selection: selection)
        case .insertTable:
            MarkdownWritingTools.insertTable(in: source, selection: selection)
        case .insertTableRowBelow:
            MarkdownWritingTools.insertTableRow(in: source, selection: selection, above: false)
        case .insertTableRowAbove:
            MarkdownWritingTools.insertTableRow(in: source, selection: selection, above: true)
        case .insertTableColumn:
            MarkdownWritingTools.insertTableColumn(in: source, selection: selection)
        case .deleteTableRow:
            MarkdownWritingTools.deleteTableRow(in: source, selection: selection)
        case .deleteTableColumn:
            MarkdownWritingTools.deleteTableColumn(in: source, selection: selection)
        case .alignTableColumnLeft:
            MarkdownWritingTools.setTableColumnAlignment(.left, in: source, selection: selection)
        case .alignTableColumnCenter:
            MarkdownWritingTools.setTableColumnAlignment(.center, in: source, selection: selection)
        case .alignTableColumnRight:
            MarkdownWritingTools.setTableColumnAlignment(.right, in: source, selection: selection)
        case .formatTable:
            MarkdownWritingTools.formatTable(in: source, selection: selection)
        case .moveTableRowUp:
            MarkdownWritingTools.moveTableRow(in: source, selection: selection, direction: -1)
        case .moveTableRowDown:
            MarkdownWritingTools.moveTableRow(in: source, selection: selection, direction: 1)
        case .insertCallout(let kind):
            MarkdownWritingTools.insertCallout(kind, in: source, selection: selection)
        }
    }
}

private enum PaletteItem: Hashable, Identifiable {
    case document(DocumentCommand)
    case editing(DocumentEditingCommand)

    var id: Self { self }

    var title: String {
        switch self {
        case .document(let command): command.title
        case .editing(let command): command.title
        }
    }

    var subtitle: String? {
        switch self {
        case .document(let command): command.subtitle
        case .editing(let command): command.subtitle
        }
    }
}

struct DocumentCommandPalette: View {
    let headings: [OutlineHeading]
    let sourceVersion: DocumentSourceVersion
    let choose: (DocumentCommand) -> Void
    let dismiss: () -> Void
    var onEditingCommand: ((DocumentEditingCommand) -> Void)? = nil
    @State private var query = ""
    @State private var selected: PaletteItem?
    @FocusState private var queryFocused: Bool

    private static let baseCommandsWithoutEditing: [PaletteItem] = {
        var base: [PaletteItem] = ShaleViewMode.allCases.map { .document(.mode($0)) }
            + [.document(.focusEditor), .document(.find), .document(.printDocument), .document(.openSettings)]
        #if os(macOS)
        base.append(.document(.toggleFloating))
        #endif
        return base
    }()

    private static let baseCommandsWithEditing: [PaletteItem] =
        baseCommandsWithoutEditing + DocumentEditingCommand.allCases.map(PaletteItem.editing)

    private var items: [PaletteItem] {
        let base = onEditingCommand != nil ? Self.baseCommandsWithEditing : Self.baseCommandsWithoutEditing
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if headings.isEmpty && search.isEmpty {
            return base
        }
        var all: [PaletteItem] = []
        all.reserveCapacity(base.count + headings.count)
        all.append(contentsOf: base)
        for heading in headings {
            all.append(.document(.heading(heading, sourceVersion)))
        }
        guard !search.isEmpty else { return all }
        return all.filter {
            $0.title.localizedStandardContains(search)
                || $0.subtitle?.localizedStandardContains(search) == true
        }
    }

    var body: some View {
        let currentItems = items
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    #if os(macOS)
                    // macOS sheets only show confirm/cancel toolbar items, so the field is a list row.
                    Section { queryField(choices: currentItems) }
                    #endif
                    Section {
                        if currentItems.isEmpty {
                            ContentUnavailableView("No commands", systemImage: "magnifyingglass")
                        } else {
                            ForEach(currentItems) { item in row(item) }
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
                        queryField(choices: currentItems).frame(minWidth: 160, idealWidth: 260, maxWidth: 400)
                    }
                    .axisBehavior(.horizontalOnly)
                } else {
                    ToolbarItem(placement: .principal) {
                        queryField(choices: currentItems).frame(minWidth: 160, idealWidth: 260, maxWidth: 400)
                    }
                }
                #else
                ToolbarItem(placement: .principal) {
                    queryField(choices: currentItems).frame(minWidth: 160, idealWidth: 260, maxWidth: 400)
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
        .onChange(of: currentItems, initial: true) { _, matches in
            if case .document(.heading(_, let version))? = selected, version != sourceVersion {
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

    private func queryField(choices: [PaletteItem]) -> some View {
        TextField("Search commands", text: $query, prompt: Text("Search commands"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .focused($queryFocused)
            .accessibilityIdentifier("command-palette-query")
            .onSubmit {
                if let item = selected, choices.contains(item) { trigger(item) }
            }
            .onKeyPress(.upArrow) { move(-1, in: choices); return .handled }
            .onKeyPress(.downArrow) { move(1, in: choices); return .handled }
    }

    private func trigger(_ item: PaletteItem) {
        switch item {
        case .document(let command):
            choose(command)
        case .editing(let command):
            onEditingCommand?(command)
        }
    }

    private func row(_ item: PaletteItem) -> some View {
        Button { trigger(item) } label: {
            VStack(alignment: .leading) {
                Text(item.title)
                if let subtitle = item.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(selected == item ? Color.accentColor.opacity(0.16) : nil)
        .accessibilityAddTraits(selected == item ? .isSelected : [])
        .id(item)
    }

    private func move(_ offset: Int, in choices: [PaletteItem]) {
        guard !choices.isEmpty else { return }
        let index = selected.flatMap { choices.firstIndex(of: $0) } ?? (offset > 0 ? -1 : 0)
        selected = choices[(index + offset + choices.count) % choices.count]
    }
}
