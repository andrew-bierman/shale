import SwiftUI
import ShaleCore

struct SourceReveal: Equatable {
    let id = UUID()
    let source: String
    let range: NSRange
}

@MainActor
final class SourceEditorAccess {
    fileprivate weak var view: NativeSourceTextView?
    fileprivate var handledFocus: UUID?
    private(set) var inputEnabled = true

    var isFocused: Bool { view?.editorFocused ?? false }

    func resignFocus() {
        guard let view, view.editorFocused else { return }
        view.resignEditorFocus()
    }

    func setInputEnabled(_ enabled: Bool) {
        inputEnabled = enabled
        if !enabled { resignFocus() }
        view?.isEditable = enabled
    }

    func displays(_ source: String) -> Bool {
        guard let view, view.window != nil, !view.isComposing else { return false }
        return view.source.hasSameUTF16(as: source)
    }

    @discardableResult
    func applyEdit(_ build: (String, NSRange) -> MarkdownEdit?) -> Bool {
        guard let view, view.isEditable, !view.isComposing else { return false }
        guard let edit = build(view.source, view.sourceSelection) else { return false }
        return view.applyMarkdownEdit(edit)
    }
}

private extension String {
    /// Fast UTF-16 equality check that short-circuits on shared contiguous UTF-8 buffer identity
    /// or mismatched UTF-16 code-unit lengths before falling back to a full elementwise comparison.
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

@MainActor
struct SourceEditor {
    @Binding var text: String
    let access: SourceEditorAccess
    let reveal: SourceReveal?
    let highlight: Bool
    let focusRequest: UUID?
    var contentPadding: CGFloat = 16
    var maxReadingWidth: CGFloat? = nil
    var fontSize: CGFloat = 15
    var palette: EditorPalette? = nil

    @MainActor
    final class Coordinator: NSObject {
        var editor: SourceEditor
        private var handledReveal: UUID?
        private var pendingUpdate = false
        private var synchronizedSource: String
        private var loadingSource = false

        init(_ editor: SourceEditor) {
            self.editor = editor
            synchronizedSource = editor.text
        }

        func textChanged(in view: NativeSourceTextView) {
            guard !view.isComposing, !loadingSource else { return }
            if !acceptDocumentChange(in: view) {
                let source = view.source
                if !source.hasSameUTF16(as: synchronizedSource) {
                    synchronizedSource = source
                    editor.text = source
                }
            }
            scheduleUpdate(in: view)
        }

        @discardableResult
        func acceptDocumentChange(in view: NativeSourceTextView) -> Bool {
            guard !view.isComposing else { return false }
            let source = editor.text
            guard !source.hasSameUTF16(as: synchronizedSource) else { return false }
            synchronizedSource = source
            if !view.source.hasSameUTF16(as: source) {
                #if os(macOS)
                let savedOrigin = view.enclosingScrollView?.contentView.bounds.origin
                #endif
                let selection = view.sourceSelection
                let length = source.utf16.count
                let location = min(selection.location, length)
                loadingSource = true
                view.showMatch(nil)
                view.source = source
                view.sourceSelection = NSRange(location: location, length: min(selection.length, length - location))
                loadingSource = false
                #if os(macOS)
                if let savedOrigin, let scroll = view.enclosingScrollView {
                    scroll.contentView.scroll(to: savedOrigin)
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                #endif
            }
            return true
        }

        func scheduleUpdate(in view: NativeSourceTextView) {
            guard !pendingUpdate else { return }
            pendingUpdate = true
            Task { [weak self, weak view] in
                guard let self else { return }
                pendingUpdate = false
                guard let view, view.window != nil, !view.bounds.isEmpty, !view.isComposing else { return }
                let target = editor.reveal.flatMap { request in
                    request.source.hasSameUTF16(as: view.source) ? request : nil
                }
                view.showMatch(editor.highlight ? target?.range : nil)
                if let target, target.id != handledReveal {
                    view.scrollRangeToVisible(target.range)
                    handledReveal = target.id
                }
                if let focus = editor.focusRequest, focus != editor.access.handledFocus {
                    view.focusEditor()
                    if view.editorFocused { editor.access.handledFocus = focus }
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    fileprivate func attach(_ view: NativeSourceTextView, coordinator: Coordinator) {
        view.source = text
        view.isEditable = access.inputEnabled
        access.view = view
        view.onReady = { [weak view, weak coordinator] in
            if let view { coordinator?.scheduleUpdate(in: view) }
        }
        view.onCompositionEnd = { [weak view, weak coordinator] in
            if let view { coordinator?.textChanged(in: view) }
        }
    }

    @MainActor
    fileprivate func update(_ view: NativeSourceTextView, coordinator: Coordinator) {
        coordinator.editor = self
        coordinator.acceptDocumentChange(in: view)
        coordinator.scheduleUpdate(in: view)
    }
}

#if os(macOS)
import AppKit

private final class SourceEditorScrollView: NSScrollView {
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

extension SourceEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = SourceEditorScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        let view = NativeSourceTextView(frame: CGRect(origin: .zero, size: scroll.contentSize))
        view.isRichText = false
        view.importsGraphics = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.drawsBackground = false
        if #available(macOS 15.0, *) {
            view.writingToolsBehavior = .complete
        }
        view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if let palette {
            view.textColor = palette.text
            view.insertionPointColor = palette.accent
        }
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel("Markdown editor")
        attach(view, coordinator: context.coordinator)
        view.delegate = context.coordinator
        scroll.documentView = view
        view.contentPadding = contentPadding
        view.maxReadingWidth = maxReadingWidth
        view.updateInsetsForViewport()
        scroll.viewportChanged = { [weak view] in view?.updateInsetsForViewport() }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NativeSourceTextView else { return }
        if view.font?.pointSize != fontSize {
            view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        }
        if let palette {
            if view.textColor != palette.text { view.textColor = palette.text }
            if view.insertionPointColor != palette.accent { view.insertionPointColor = palette.accent }
        }
        view.contentPadding = contentPadding
        view.maxReadingWidth = maxReadingWidth
        view.updateInsetsForViewport()
        update(view, coordinator: context.coordinator)
    }
}

extension SourceEditor.Coordinator: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        if let view = notification.object as? NativeSourceTextView { textChanged(in: view) }
    }
}

final class NativeSourceTextView: NSTextView {
    var onReady: (() -> Void)?
    var onCompositionEnd: (() -> Void)?
    var contentPadding: CGFloat = 16
    var maxReadingWidth: CGFloat?
    private var markedMatch: NSRange?

    func updateInsetsForViewport() {
        let width = enclosingScrollView?.contentView.bounds.width ?? bounds.width
        let horizontal = EditorReadingLayout.horizontalInset(
            viewportWidth: width,
            contentPadding: contentPadding,
            maxContentWidth: maxReadingWidth
        )
        let target = NSSize(width: horizontal, height: contentPadding)
        if textContainerInset != target { textContainerInset = target }
    }

    var source: String {
        get { string }
        set { string = newValue }
    }
    var sourceSelection: NSRange {
        get { selectedRange() }
        set { setSelectedRange(newValue) }
    }
    var isComposing: Bool { hasMarkedText() }
    var editorFocused: Bool { window?.firstResponder === self }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onReady?()
    }

    override func unmarkText() {
        super.unmarkText()
        onCompositionEnd?()
    }

    func focusEditor() { window?.makeFirstResponder(self) }
    func resignEditorFocus() { window?.makeFirstResponder(nil) }

    func applyMarkdownEdit(_ edit: MarkdownEdit) -> Bool {
        let ns = string as NSString
        guard edit.range.location >= 0, NSMaxRange(edit.range) <= ns.length else { return false }
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return false }
        textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        setSelectedRange(edit.selection)
        didChangeText()
        return true
    }

    func showMatch(_ range: NSRange?) {
        guard markedMatch != range else { return }
        if let markedMatch {
            let valid = NSIntersectionRange(markedMatch, NSRange(location: 0, length: string.utf16.count))
            if valid.length > 0 {
                layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: valid)
            }
        }
        layer?.sublayers?.first(where: { $0.name == "Find insertion position" })?.removeFromSuperlayer()
        markedMatch = nil
        guard let range else { return }
        if range.length > 0 {
            layoutManager?.addTemporaryAttribute(.backgroundColor, value: NSColor.systemOrange.withAlphaComponent(0.4), forCharacterRange: range)
            markedMatch = range
        } else if let window {
            wantsLayer = true
            let screenRect = firstRect(forCharacterRange: range, actualRange: nil)
            let caret = CALayer()
            caret.name = "Find insertion position"
            caret.frame = convert(window.convertFromScreen(screenRect), from: nil)
            caret.frame.size.width = 3
            caret.backgroundColor = NSColor.systemOrange.cgColor
            layer?.addSublayer(caret)
            markedMatch = range
        }
    }
}
#else
import UIKit

extension SourceEditor: UIViewRepresentable {
    func makeUIView(context: Context) -> NativeSourceTextView {
        let view = NativeSourceTextView()
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.contentPadding = contentPadding
        view.maxReadingWidth = maxReadingWidth
        view.updateInsetsForViewport()
        view.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: fontSize, weight: .regular))
        if let palette {
            view.textColor = palette.text
            view.tintColor = palette.accent
        }
        view.adjustsFontForContentSizeCategory = true
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        if #available(iOS 18.0, *) {
            view.writingToolsBehavior = .complete
        }
        view.accessibilityLabel = "Markdown editor"
        attach(view, coordinator: context.coordinator)
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: NativeSourceTextView, context: Context) {
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: fontSize, weight: .regular))
        if view.font != font { view.font = font }
        if let palette {
            if view.textColor != palette.text { view.textColor = palette.text }
            if view.tintColor != palette.accent { view.tintColor = palette.accent }
        }
        if view.contentPadding != contentPadding || view.maxReadingWidth != maxReadingWidth {
            view.contentPadding = contentPadding
            view.maxReadingWidth = maxReadingWidth
            view.updateInsetsForViewport()
        }
        update(view, coordinator: context.coordinator)
    }
}

extension SourceEditor.Coordinator: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        if let view = textView as? NativeSourceTextView { textChanged(in: view) }
    }
}

final class NativeSourceTextView: UITextView {
    var onReady: (() -> Void)?
    var onCompositionEnd: (() -> Void)?
    var contentPadding: CGFloat = 16
    var maxReadingWidth: CGFloat?
    private var lastLayoutWidth: CGFloat = 0
    private let matchLayer = CAShapeLayer()
    private var markedMatch: NSRange?

    var source: String {
        get { text }
        set { text = newValue }
    }
    var sourceSelection: NSRange {
        get { selectedRange }
        set { selectedRange = newValue }
    }
    var isComposing: Bool { markedTextRange != nil }
    var editorFocused: Bool { isFirstResponder }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onReady?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if abs(bounds.width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = bounds.width
            updateInsetsForViewport()
        }
        drawMatch()
    }

    func updateInsetsForViewport() {
        let horizontal = EditorReadingLayout.horizontalInset(
            viewportWidth: bounds.width,
            contentPadding: contentPadding,
            maxContentWidth: maxReadingWidth
        )
        let target = UIEdgeInsets(
            top: contentPadding * 0.75,
            left: horizontal,
            bottom: contentPadding * 0.75,
            right: horizontal
        )
        if textContainerInset != target { textContainerInset = target }
    }

    override func unmarkText() {
        super.unmarkText()
        onCompositionEnd?()
    }

    func focusEditor() { becomeFirstResponder() }
    func resignEditorFocus() { resignFirstResponder() }

    func applyMarkdownEdit(_ edit: MarkdownEdit) -> Bool {
        let ns = source as NSString
        guard edit.range.location >= 0, NSMaxRange(edit.range) <= ns.length else { return false }
        guard let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length),
              let target = textRange(from: start, to: end) else { return false }
        replace(target, withText: edit.replacement)
        selectedRange = edit.selection
        return true
    }

    func showMatch(_ range: NSRange?) {
        markedMatch = range
        drawMatch()
    }

    private func drawMatch() {
        matchLayer.path = nil
        guard let range = markedMatch,
              let start = position(from: beginningOfDocument, offset: range.location),
              let end = position(from: start, offset: range.length),
              let match = textRange(from: start, to: end) else { return }
        let path = CGMutablePath()
        if range.length == 0 {
            var rect = caretRect(for: start)
            rect.size.width = 3
            path.addRect(rect)
        } else {
            for selection in selectionRects(for: match) where !selection.rect.isEmpty {
                path.addRect(selection.rect)
            }
        }
        if matchLayer.superlayer == nil { layer.addSublayer(matchLayer) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        matchLayer.fillColor = UIColor.systemOrange.withAlphaComponent(range.length == 0 ? 1 : 0.4).cgColor
        matchLayer.path = path
        CATransaction.commit()
    }
}
#endif
