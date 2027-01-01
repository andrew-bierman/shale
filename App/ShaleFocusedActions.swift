import SwiftUI
import ShaleCore

enum ShaleViewMode: String, CaseIterable, Identifiable, Sendable {
    case preview = "Preview"
    case inline = "Inline"
    case edit = "Edit"
    case split = "Split"

    /// The view for anyone who has not picked one. `ShaleConfig` holds the choice.
    static let standard = ShaleViewMode(rawValue: ShaleConfig.defaultConfig.defaultViewMode)!

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .preview: "eye"
        case .inline: "doc.richtext"
        case .edit: "pencil"
        case .split: "rectangle.split.2x1"
        }
    }
}

enum ShaleWritingMode: String, CaseIterable, Identifiable, Sendable {
    case normal = "Normal"
    case focus = "Focus"
    case typewriter = "Typewriter"
    case zen = "Zen"

    var id: Self { self }
}

private struct ShaleWritingModeKey: FocusedValueKey {
    typealias Value = Binding<ShaleWritingMode>
}

private struct ShaleViewModeKey: FocusedValueKey {
    typealias Value = Binding<ShaleViewMode>
}

private struct ShaleFindActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleFindStepActionKey: FocusedValueKey {
    typealias Value = (Int) -> Void
}

private struct ShaleCommandPaletteActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleInlineFormatActionKey: FocusedValueKey {
    typealias Value = (MarkdownFormatAction) -> Void
}

private struct ShaleToggleFormattingBarKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleToggleFloatingActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleSnapTopRightActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleToggleFoldActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleFoldCodeBlocksActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleUnfoldAllActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleToggleTitleBarActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleToggleSidebarActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleSaveActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ShaleOpenActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var shaleWritingMode: Binding<ShaleWritingMode>? {
        get { self[ShaleWritingModeKey.self] }
        set { self[ShaleWritingModeKey.self] = newValue }
    }

    var shaleViewMode: Binding<ShaleViewMode>? {
        get { self[ShaleViewModeKey.self] }
        set { self[ShaleViewModeKey.self] = newValue }
    }

    var shaleFindAction: (() -> Void)? {
        get { self[ShaleFindActionKey.self] }
        set { self[ShaleFindActionKey.self] = newValue }
    }

    var shaleFindStepAction: ((Int) -> Void)? {
        get { self[ShaleFindStepActionKey.self] }
        set { self[ShaleFindStepActionKey.self] = newValue }
    }

    var shaleCommandPaletteAction: (() -> Void)? {
        get { self[ShaleCommandPaletteActionKey.self] }
        set { self[ShaleCommandPaletteActionKey.self] = newValue }
    }

    var shaleInlineFormatAction: ((MarkdownFormatAction) -> Void)? {
        get { self[ShaleInlineFormatActionKey.self] }
        set { self[ShaleInlineFormatActionKey.self] = newValue }
    }

    var shaleToggleFormattingBar: (() -> Void)? {
        get { self[ShaleToggleFormattingBarKey.self] }
        set { self[ShaleToggleFormattingBarKey.self] = newValue }
    }

    var shaleToggleFloatingAction: (() -> Void)? {
        get { self[ShaleToggleFloatingActionKey.self] }
        set { self[ShaleToggleFloatingActionKey.self] = newValue }
    }

    var shaleSnapTopRightAction: (() -> Void)? {
        get { self[ShaleSnapTopRightActionKey.self] }
        set { self[ShaleSnapTopRightActionKey.self] = newValue }
    }

    var shaleToggleFoldAction: (() -> Void)? {
        get { self[ShaleToggleFoldActionKey.self] }
        set { self[ShaleToggleFoldActionKey.self] = newValue }
    }

    var shaleFoldCodeBlocksAction: (() -> Void)? {
        get { self[ShaleFoldCodeBlocksActionKey.self] }
        set { self[ShaleFoldCodeBlocksActionKey.self] = newValue }
    }

    var shaleUnfoldAllAction: (() -> Void)? {
        get { self[ShaleUnfoldAllActionKey.self] }
        set { self[ShaleUnfoldAllActionKey.self] = newValue }
    }

    var shaleToggleTitleBarAction: (() -> Void)? {
        get { self[ShaleToggleTitleBarActionKey.self] }
        set { self[ShaleToggleTitleBarActionKey.self] = newValue }
    }

    var shaleToggleSidebarAction: (() -> Void)? {
        get { self[ShaleToggleSidebarActionKey.self] }
        set { self[ShaleToggleSidebarActionKey.self] = newValue }
    }

    var shaleSaveAction: (() -> Void)? {
        get { self[ShaleSaveActionKey.self] }
        set { self[ShaleSaveActionKey.self] = newValue }
    }

    var shaleOpenAction: (() -> Void)? {
        get { self[ShaleOpenActionKey.self] }
        set { self[ShaleOpenActionKey.self] = newValue }
    }
}

enum DocumentAction: Hashable, CaseIterable {
    case print
    case savePDF
    case saveHTML
    case sharePDF
    case shareHTML
    case copyFormatted
    case copyMarkdown

    var title: String {
        switch self {
        case .print: "Print…"
        case .savePDF: "Save as PDF…"
        case .saveHTML: "Save as HTML…"
        case .sharePDF: "Share PDF…"
        case .shareHTML: "Share HTML…"
        case .copyFormatted: "Copy as Formatted Text"
        case .copyMarkdown: "Copy as Markdown"
        }
    }
}

struct FocusedDocumentActions {
    let canRun: Bool
    let run: @MainActor (DocumentAction) -> Void
}

extension FocusedValues {
    @Entry var documentActions: FocusedDocumentActions?
}

/// The files the More menu offers to reopen.
struct RecentFilesMenu {
    let files: RecentFiles
    let open: (RecentFile) -> Void
    let clear: () -> Void
}
