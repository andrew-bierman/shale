import SwiftUI
import ShaleCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class EditorConnection {
    var toggle: ((TaskListItem, String) -> Void)?

    #if os(iOS)
    // Keyboard notifications identify a display. The most recently focused editor
    // disambiguates document scenes with separate key windows on that display.
    private static let keyboardOwners = NSMapTable<UIScreen, UITextView>.weakToWeakObjects()

    weak var mobileEditor: UITextView?

    static func recordKeyboardOwner(_ editor: UITextView) {
        guard let screen = editor.window?.windowScene?.screen else { return }
        keyboardOwners.setObject(editor, forKey: screen)
    }

    func ownsKeyboard(on screen: UIScreen) -> Bool {
        guard let editor = mobileEditor, editor.window?.windowScene?.screen === screen else { return false }
        return Self.keyboardOwners.object(forKey: screen) === editor
    }
    #endif
}

@MainActor
private final class EditorChanges {
    var text: Binding<String>
    var replacing = false
    private var composing = false
    private var pending: [(task: TaskListItem, renderedText: String)] = []

    init(text: Binding<String>) {
        self.text = text
    }

    func synchronize(native: String, marked: Bool, replace: (String) -> Void) {
        guard !replacing, !marked, !composing else { return }
        let value = text.wrappedValue
        guard !native.hasSameUTF8(as: value) else { return }
        replacing = true
        replace(value)
        replacing = false
    }

    func enqueue(_ task: TaskListItem, renderedText: String) {
        pending.append((task, renderedText))
    }

    func nativeChanged(_ value: String, marked: Bool) {
        guard !replacing else { return }
        composing = marked
        if !marked && !value.hasSameUTF8(as: text.wrappedValue) {
            text.wrappedValue = value
        }
    }

    func finishComposition(_ value: String, marked: Bool) -> [NSRange] {
        guard !marked, !replacing else { return [] }
        if composing {
            nativeChanged(value, marked: false)
        }
        let ranges = pending.compactMap {
            TaskListEditor.taskStateRange(for: $0.task, renderedIn: $0.renderedText, current: value)
        }
        pending.removeAll()
        return ranges
    }

    static func checkboxReplacement(in value: String, at range: NSRange) -> String? {
        let text = value as NSString
        guard range.location > 0, NSMaxRange(range) < text.length else { return nil }
        let checkbox = text.substring(with: NSRange(location: range.location - 1, length: 3))
        switch checkbox {
        case "[ ]": return "x"
        case "[x]", "[X]": return " "
        default: return nil
        }
    }

    static func clamp(_ range: NSRange, in value: String) -> NSRange {
        let string = value as NSString
        let start = min(range.location, string.length)
        let length = min(range.length, string.length - start)
        if length == 0 {
            let insertion = start < string.length ? string.rangeOfComposedCharacterSequence(at: start).location : start
            return NSRange(location: insertion, length: 0)
        }
        return string.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: length))
    }
}

private extension String {
    func hasSameUTF8(as other: String) -> Bool {
        let lhsUTF8 = utf8
        let rhsUTF8 = other.utf8
        guard lhsUTF8.count == rhsUTF8.count else { return false }
        let shared = lhsUTF8.withContiguousStorageIfAvailable { lhsBuf in
            rhsUTF8.withContiguousStorageIfAvailable { rhsBuf in
                lhsBuf.baseAddress == rhsBuf.baseAddress
            }
        }
        if shared == true { return true }
        return lhsUTF8.elementsEqual(rhsUTF8)
    }
}

#if os(macOS)
private extension MacMarkdownTextView {
    func updateReadingInsets(viewportWidth: CGFloat, maxReadingWidth: CGFloat?) {
        let horizontal = EditorReadingLayout.horizontalInset(
            viewportWidth: viewportWidth,
            contentPadding: 12,
            maxContentWidth: maxReadingWidth
        )
        let target = NSSize(width: horizontal, height: 12)
        if textContainerInset != target { textContainerInset = target }
    }
}

struct NativeMarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    let isEditing: Bool
    let connection: EditorConnection
    let mode: ShaleWritingMode
    let palette: EditorPalette
    let highContrast: Bool
    var maxReadingWidth: CGFloat? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = EditorScrollView()
        let editor = MacMarkdownTextView(frame: .zero)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        editor.drawsBackground = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.minSize = NSSize(width: 0, height: 0)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        scroll.documentView = editor
        let coordinator = context.coordinator
        coordinator.maxReadingWidth = maxReadingWidth
        editor.updateReadingInsets(viewportWidth: scroll.contentView.bounds.width, maxReadingWidth: maxReadingWidth)
        scroll.viewportChanged = { [weak editor, weak coordinator] in
            let width = editor?.enclosingScrollView?.contentView.bounds.width ?? 0
            editor?.updateReadingInsets(viewportWidth: width, maxReadingWidth: coordinator?.maxReadingWidth)
            editor?.schedulePresentation()
        }
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        editor.textColor = .textColor
        editor.setAccessibilityLabel("Markdown Editor")
        editor.string = text
        editor.delegate = context.coordinator
        connection.toggle = { [weak editor, weak coordinator] task, renderedText in
            guard let editor, let coordinator else { return }
            coordinator.changes.enqueue(task, renderedText: renderedText)
            coordinator.applyPending(to: editor)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? MacMarkdownTextView else { return }
        if editor.isEditable != isEditing {
            if !isEditing && editor.window?.firstResponder === editor {
                editor.window?.makeFirstResponder(nil)
            }
            editor.isEditable = isEditing
            editor.isSelectable = isEditing
        }
        let changes = context.coordinator.changes
        changes.text = $text
        changes.synchronize(native: editor.string, marked: editor.hasMarkedText()) { value in
            let ranges = editor.selectedRanges.map { EditorChanges.clamp($0.rangeValue, in: value) }
            editor.textStorage?.replaceCharacters(in: NSRange(location: 0, length: editor.string.utf16.count), with: value)
            // The editor's recorded undo ranges describe the replaced text. The undo
            // manager is shared with the window, so only drop the editor's own actions.
            if let storage = editor.textStorage {
                editor.undoManager?.removeAllActions(withTarget: storage)
            }
            editor.undoManager?.removeAllActions(withTarget: editor)
            editor.selectedRanges = ranges.map { NSValue(range: $0) }
            editor.schedulePresentation(caretMoved: true)
        }
        context.coordinator.maxReadingWidth = maxReadingWidth
        editor.updateReadingInsets(viewportWidth: scroll.contentView.bounds.width, maxReadingWidth: maxReadingWidth)
        editor.configure(mode: mode, palette: palette, highContrast: highContrast)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        fileprivate let changes: EditorChanges
        var maxReadingWidth: CGFloat?

        init(text: Binding<String>) {
            changes = EditorChanges(text: text)
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? MacMarkdownTextView else { return }
            changes.nativeChanged(editor.string, marked: editor.hasMarkedText())
            editor.schedulePresentation(caretMoved: true)
            schedulePending(for: editor)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let editor = notification.object as? MacMarkdownTextView, !changes.replacing else { return }
            editor.schedulePresentation(caretMoved: true)
            schedulePending(for: editor)
        }

        private func schedulePending(for editor: NSTextView) {
            Task { @MainActor [weak self, weak editor] in
                guard let editor else { return }
                self?.applyPending(to: editor)
            }
        }

        fileprivate func applyPending(to editor: NSTextView) {
            for range in changes.finishComposition(editor.string, marked: editor.hasMarkedText()) {
                guard let replacement = EditorChanges.checkboxReplacement(in: editor.string, at: range),
                      editor.shouldChangeText(in: range, replacementString: replacement) else { continue }
                let selections = editor.selectedRanges
                editor.textStorage?.replaceCharacters(in: range, with: replacement)
                editor.selectedRanges = selections
                editor.didChangeText()
            }
        }
    }
}
#else
private func updateReadingInsets(of editor: UITextView, maxReadingWidth: CGFloat?) {
    let horizontal = EditorReadingLayout.horizontalInset(
        viewportWidth: editor.bounds.width,
        contentPadding: 12,
        maxContentWidth: maxReadingWidth
    )
    let target = UIEdgeInsets(top: 12, left: horizontal, bottom: 12, right: horizontal)
    if editor.textContainerInset != target { editor.textContainerInset = target }
}

struct NativeMarkdownEditor: UIViewRepresentable {
    @Binding var text: String
    let isEditing: Bool
    let connection: EditorConnection
    let mode: ShaleWritingMode
    let palette: EditorPalette
    let highContrast: Bool
    var maxReadingWidth: CGFloat? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeUIView(context: Context) -> MobileMarkdownTextView {
        let editor = MobileMarkdownTextView(textKit1Frame: .zero)
        editor.alwaysBounceVertical = true
        editor.keyboardDismissMode = .interactive
        editor.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        editor.adjustsFontForContentSizeCategory = true
        editor.allowsEditingTextAttributes = false
        editor.smartQuotesType = .no
        editor.smartDashesType = .no
        editor.smartInsertDeleteType = .no
        editor.autocorrectionType = .no
        editor.autocapitalizationType = .none
        editor.accessibilityLabel = "Markdown Editor"
        editor.text = text
        editor.delegate = context.coordinator
        connection.mobileEditor = editor
        let coordinator = context.coordinator
        coordinator.maxReadingWidth = maxReadingWidth
        updateReadingInsets(of: editor, maxReadingWidth: maxReadingWidth)
        editor.viewportChanged = { [weak editor, weak coordinator] in
            guard let editor else { return }
            updateReadingInsets(of: editor, maxReadingWidth: coordinator?.maxReadingWidth)
        }
        connection.toggle = { [weak editor, weak coordinator] task, renderedText in
            guard let editor, let coordinator else { return }
            coordinator.changes.enqueue(task, renderedText: renderedText)
            coordinator.applyPending(to: editor)
        }
        return editor
    }

    func updateUIView(_ editor: MobileMarkdownTextView, context: Context) {
        if editor.isEditable != isEditing {
            if !isEditing {
                editor.resignFirstResponder()
            }
            editor.isEditable = isEditing
            editor.isSelectable = isEditing
        }
        let changes = context.coordinator.changes
        changes.text = $text
        changes.synchronize(native: editor.text, marked: editor.markedTextRange != nil) { value in
            let range = EditorChanges.clamp(editor.selectedRange, in: value)
            editor.textStorage.replaceCharacters(in: NSRange(location: 0, length: editor.text.utf16.count), with: value)
            // The recorded undo ranges describe the replaced text.
            editor.undoManager?.removeAllActions()
            editor.selectedRange = range
            editor.schedulePresentation(caretMoved: true)
        }
        context.coordinator.maxReadingWidth = maxReadingWidth
        updateReadingInsets(of: editor, maxReadingWidth: maxReadingWidth)
        editor.configure(mode: mode, palette: palette, highContrast: highContrast)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        fileprivate let changes: EditorChanges
        var maxReadingWidth: CGFloat?

        init(text: Binding<String>) {
            changes = EditorChanges(text: text)
        }

        func textViewDidBeginEditing(_ editor: UITextView) {
            EditorConnection.recordKeyboardOwner(editor)
        }

        func textViewDidChange(_ editor: UITextView) {
            changes.nativeChanged(editor.text, marked: editor.markedTextRange != nil)
            (editor as? MobileMarkdownTextView)?.schedulePresentation(caretMoved: true)
            schedulePending(for: editor)
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            (scrollView as? MobileMarkdownTextView)?.noteManualScroll()
        }

        func textViewDidChangeSelection(_ editor: UITextView) {
            guard !changes.replacing else { return }
            (editor as? MobileMarkdownTextView)?.schedulePresentation(caretMoved: true)
            schedulePending(for: editor)
        }

        private func schedulePending(for editor: UITextView) {
            Task { @MainActor [weak self, weak editor] in
                guard let editor else { return }
                self?.applyPending(to: editor)
            }
        }

        fileprivate func applyPending(to editor: UITextView) {
            for range in changes.finishComposition(editor.text, marked: editor.markedTextRange != nil) {
                guard let replacement = EditorChanges.checkboxReplacement(in: editor.text, at: range) else { continue }
                replaceTask(in: editor, range: range, with: replacement)
            }
        }

        private func replaceTask(in editor: UITextView, range: NSRange, with replacement: String) {
            let selection = editor.selectedRange
            editor.selectedRange = range
            editor.insertText(replacement)
            editor.selectedRange = selection
            changes.nativeChanged(editor.text, marked: false)
        }
    }
}
#endif
