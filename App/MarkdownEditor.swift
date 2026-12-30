import SwiftUI
import ShaleCore

@MainActor
private protocol MarkdownTextInput: AnyObject {
    var markdown: String { get }
    var caretRange: NSRange { get set }
    var undoManager: UndoManager? { get }
    var didEdit: ((String, NSRange) -> Void)? { get set }
    func replaceMarkdown(_ range: NSRange, with text: String)
}

extension MarkdownTextInput {
    func apply(_ edit: MarkdownEdit) {
        let text = markdown as NSString
        let original = text.substring(with: edit.range)
        if original == edit.replacement {
            caretRange = edit.selection
        } else {
            applyReplacement(edit.range, text: edit.replacement, selection: edit.selection)
        }
    }

    private func applyReplacement(_ range: NSRange, text: String, selection: NSRange) {
        let previous = (markdown as NSString).substring(with: range)
        let previousSelection = caretRange
        let inverse = NSRange(location: range.location, length: text.utf16.count)
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.applyReplacement(inverse, text: previous, selection: previousSelection)
            }
        }
        replaceMarkdown(range, with: text)
        caretRange = selection
        didEdit?(markdown, caretRange)
    }
}

private extension String {
    func hasSameUTF16(as other: String) -> Bool {
        let sharedStorage = utf8.withContiguousStorageIfAvailable { lhsBuf in
            other.utf8.withContiguousStorageIfAvailable { rhsBuf in
                lhsBuf.count == rhsBuf.count && lhsBuf.baseAddress == rhsBuf.baseAddress
            }
        }
        if sharedStorage == true {
            return true
        }
        let lhsUTF16 = utf16
        let rhsUTF16 = other.utf16
        guard lhsUTF16.count == rhsUTF16.count else { return false }
        return lhsUTF16.elementsEqual(rhsUTF16)
    }
}

struct MarkdownEditor {
    @Binding var text: String
    @Binding var selection: NSRange
    var isEditable = true
    var maxReadingWidth: CGFloat? = nil

    fileprivate func edited(to value: String, selection newSelection: NSRange) {
        // Canonically equivalent Unicode strings can have different UTF-16 indices.
        if !text.hasSameUTF16(as: value) { text = value }
        if selection != newSelection { selection = newSelection }
    }

    fileprivate func selection(in value: String) -> NSRange {
        let count = value.utf16.count
        if selection.location >= 0,
           selection.length >= 0,
           selection.location <= count,
           selection.length <= count - selection.location,
           Range(selection, in: value) != nil {
            return selection
        }
        return NSRange(location: count, length: 0)
    }
}

#if os(macOS)
import AppKit

private final class MarkdownEditorScrollView: NSScrollView {
    var viewportChanged: (() -> Void)?
    private var lastWidth: CGFloat = 0

    override func layout() {
        super.layout()
        let width = contentView.bounds.width
        guard abs(width - lastWidth) > 0.5 else { return }
        lastWidth = width
        viewportChanged?()
    }
}

extension MarkdownEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = MarkdownEditorScrollView()
        let editor = AppKitMarkdownInput(frame: scroll.bounds)
        editor.autoresizingMask = .width
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: scroll.bounds.width, height: .greatestFiniteMagnitude)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.maxReadingWidth = maxReadingWidth
        editor.setAccessibilityLabel("Markdown editor")
        editor.delegate = editor
        scroll.hasVerticalScroller = true
        scroll.documentView = editor
        editor.updateInsetsForViewport()
        scroll.viewportChanged = { [weak editor] in editor?.updateInsetsForViewport() }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? AppKitMarkdownInput else { return }
        editor.isEditable = isEditable
        editor.didEdit = nil
        if !editor.string.hasSameUTF16(as: text), !editor.hasMarkedText() {
            editor.string = text
            editor.caretRange = selection(in: text)
        } else if editor.didInstallBinding == false {
            editor.caretRange = selection(in: editor.string)
        }
        editor.didInstallBinding = true
        editor.didEdit = edited
        editor.maxReadingWidth = maxReadingWidth
        editor.updateInsetsForViewport()
    }
}

private final class AppKitMarkdownInput: NSTextView, NSTextViewDelegate, MarkdownTextInput {
    var didEdit: ((String, NSRange) -> Void)?
    var didInstallBinding = false
    var maxReadingWidth: CGFloat?
    private var handlingKey = false
    private var editingStorage = false

    func updateInsetsForViewport() {
        let width = enclosingScrollView?.contentView.bounds.width ?? bounds.width
        let horizontal = EditorReadingLayout.horizontalInset(
            viewportWidth: width,
            contentPadding: 4,
            maxContentWidth: maxReadingWidth
        )
        let target = NSSize(width: horizontal, height: 8)
        if textContainerInset != target { textContainerInset = target }
    }

    var markdown: String { string }
    var caretRange: NSRange {
        get { selectedRange() }
        set { setSelectedRange(newValue) }
    }

    override func keyDown(with event: NSEvent) {
        handlingKey = !hasMarkedText() && event.modifierFlags.intersection([.command, .control]).isEmpty
        defer { handlingKey = false }
        super.keyDown(with: event)
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let range = replacementRange.location == NSNotFound ? caretRange : replacementRange
        if isEditable, handlingKey, !hasMarkedText(), selectedRanges.count == 1,
           let input = insertString as? String, range == caretRange,
           let edit = MarkdownWritingTools.typePair(in: string, selection: range, input: input) {
            apply(edit)
        } else {
            super.insertText(insertString, replacementRange: replacementRange)
        }
    }

    override func insertTab(_ sender: Any?) {
        if isEditable, !hasMarkedText(), selectedRanges.count == 1,
           let edit = MarkdownWritingTools.tabInTable(string, selection: caretRange) {
            apply(edit)
            if !edit.fallsThrough { return }
        }
        super.insertTab(sender)
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard handlingKey, !editingStorage, !hasMarkedText(), selectedRanges.count == 1,
              undoManager?.isUndoing != true, undoManager?.isRedoing != true,
              let replacementString,
              let edit = MarkdownWritingTools.renumberList(in: string, range: affectedCharRange, replacement: replacementString) else {
            return true
        }
        apply(edit)
        return false
    }

    func replaceMarkdown(_ range: NSRange, with text: String) {
        editingStorage = true
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
        editingStorage = false
    }

    func textDidChange(_ notification: Notification) {
        if !editingStorage { didEdit?(string, caretRange) }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if !editingStorage { didEdit?(string, caretRange) }
    }
}
#elseif os(iOS)
import UIKit

extension MarkdownEditor: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let editor = UIKitMarkdownInput()
        editor.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        editor.adjustsFontForContentSizeCategory = true
        editor.smartQuotesType = .no
        editor.smartDashesType = .no
        editor.smartInsertDeleteType = .no
        editor.backgroundColor = .clear
        editor.maxReadingWidth = maxReadingWidth
        editor.updateInsetsForViewport()
        editor.accessibilityLabel = "Markdown editor"
        editor.delegate = editor
        editor.pasteDelegate = editor
        return editor
    }

    func updateUIView(_ view: UITextView, context: Context) {
        guard let editor = view as? UIKitMarkdownInput else { return }
        editor.isEditable = isEditable
        editor.didEdit = nil
        if !editor.markdown.hasSameUTF16(as: text), editor.markedTextRange == nil {
            editor.text = text
            editor.caretRange = selection(in: text)
        } else if editor.didInstallBinding == false {
            editor.caretRange = selection(in: editor.markdown)
        }
        editor.didInstallBinding = true
        editor.didEdit = edited
        if editor.maxReadingWidth != maxReadingWidth {
            editor.maxReadingWidth = maxReadingWidth
            editor.updateInsetsForViewport()
        }
    }
}

private final class UIKitMarkdownInput: UITextView, UITextViewDelegate, UITextPasteDelegate, MarkdownTextInput {
    var didEdit: ((String, NSRange) -> Void)?
    var didInstallBinding = false
    var maxReadingWidth: CGFloat?
    private var lastLayoutWidth: CGFloat = 0
    private var bypassInput = false
    private var editingStorage = false

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width - lastLayoutWidth) > 0.5 else { return }
        lastLayoutWidth = bounds.width
        updateInsetsForViewport()
    }

    func updateInsetsForViewport() {
        let horizontal = EditorReadingLayout.horizontalInset(
            viewportWidth: bounds.width,
            contentPadding: 4,
            maxContentWidth: maxReadingWidth
        )
        let target = UIEdgeInsets(top: 8, left: horizontal, bottom: 8, right: horizontal)
        if textContainerInset != target { textContainerInset = target }
    }

    var markdown: String { text ?? "" }
    var caretRange: NSRange {
        get { selectedRange }
        set { selectedRange = newValue }
    }

    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        bypassInput = true
        defer { bypassInput = false }
        super.setMarkedText(markedText, selectedRange: selectedRange)
    }

    override func unmarkText() {
        super.unmarkText()
        didEdit?(markdown, caretRange)
    }

    func textPasteConfigurationSupporting(
        _ textPasteConfigurationSupporting: any UITextPasteConfigurationSupporting,
        performPasteOf attributedString: NSAttributedString,
        to textRange: UITextRange
    ) -> UITextRange {
        let start = offset(from: beginningOfDocument, to: textRange.start)
        bypassInput = true
        defer { bypassInput = false }
        replace(textRange, withText: attributedString.string)
        let end = start + attributedString.string.utf16.count
        if let first = position(from: beginningOfDocument, offset: start),
           let last = position(from: beginningOfDocument, offset: end),
           let inserted = self.textRange(from: first, to: last) {
            caretRange = NSRange(location: end, length: 0)
            didEdit?(markdown, caretRange)
            return inserted
        }
        return textRange
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if isEditable, markedTextRange == nil, presses.count == 1,
           let key = presses.first?.key, key.keyCode == .keyboardTab, key.modifierFlags.isEmpty,
           let edit = MarkdownWritingTools.tabInTable(markdown, selection: caretRange) {
            apply(edit)
            if !edit.fallsThrough { return }
        }
        super.pressesBegan(presses, with: event)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard !bypassInput, !editingStorage, markedTextRange == nil,
              undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return true }
        if range == caretRange, let pair = MarkdownWritingTools.typePair(in: markdown, selection: range, input: text) {
            apply(pair)
            return false
        }
        if let edit = MarkdownWritingTools.renumberList(in: markdown, range: range, replacement: text) {
            apply(edit)
            return false
        }
        return true
    }

    func replaceMarkdown(_ range: NSRange, with text: String) {
        editingStorage = true
        textStorage.replaceCharacters(in: range, with: text)
        editingStorage = false
    }

    func textViewDidChange(_ textView: UITextView) {
        if !editingStorage && markedTextRange == nil { didEdit?(markdown, caretRange) }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        if !editingStorage && markedTextRange == nil { didEdit?(markdown, caretRange) }
    }
}
#endif
