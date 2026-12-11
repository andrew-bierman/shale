import SwiftUI

struct SourceReveal: Equatable {
    let id = UUID()
    let source: String
    let range: NSRange
}

@MainActor
final class SourceEditorAccess {
    fileprivate weak var view: NativeSourceTextView?
    fileprivate var handledFocus: UUID?

    var isFocused: Bool { view?.editorFocused ?? false }

    func displays(_ source: String) -> Bool {
        guard let view, view.window != nil, !view.isComposing else { return false }
        return view.source.utf16.elementsEqual(source.utf16)
    }
}

@MainActor
struct SourceEditor {
    @Binding var text: String
    let access: SourceEditorAccess
    let reveal: SourceReveal?
    let highlight: Bool
    let focusRequest: UUID?

    @MainActor
    final class Coordinator: NSObject {
        var editor: SourceEditor
        private var handledReveal: UUID?
        private var pendingUpdate = false

        init(_ editor: SourceEditor) { self.editor = editor }

        func textChanged(in view: NativeSourceTextView) {
            guard !view.isComposing else { return }
            if !view.source.utf16.elementsEqual(editor.text.utf16) {
                editor.text = view.source
            }
            scheduleUpdate(in: view)
        }

        func scheduleUpdate(in view: NativeSourceTextView) {
            guard !pendingUpdate else { return }
            pendingUpdate = true
            Task { [weak self, weak view] in
                guard let self else { return }
                pendingUpdate = false
                guard let view, view.window != nil, !view.bounds.isEmpty, !view.isComposing else { return }
                let target = editor.reveal.flatMap { request in
                    request.source.utf16.elementsEqual(view.source.utf16) ? request : nil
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
        if !view.isComposing, !view.source.utf16.elementsEqual(text.utf16) {
            let oldSelection = view.sourceSelection
            view.showMatch(nil)
            view.source = text
            let location = min(oldSelection.location, text.utf16.count)
            view.sourceSelection = NSRange(location: location, length: min(oldSelection.length, text.utf16.count - location))
        }
        coordinator.scheduleUpdate(in: view)
    }
}

#if os(macOS)
import AppKit

extension SourceEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let view = NativeSourceTextView(frame: CGRect(origin: .zero, size: scroll.contentSize))
        view.isRichText = false
        view.importsGraphics = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.drawsBackground = false
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.textContainerInset = NSSize(width: 4, height: 8)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel("Markdown editor")
        attach(view, coordinator: context.coordinator)
        view.delegate = context.coordinator
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NativeSourceTextView else { return }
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
    private var markedMatch: NSRange?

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
        view.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 17, weight: .regular))
        view.adjustsFontForContentSizeCategory = true
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.accessibilityLabel = "Markdown editor"
        attach(view, coordinator: context.coordinator)
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: NativeSourceTextView, context: Context) {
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
        drawMatch()
    }

    override func unmarkText() {
        super.unmarkText()
        onCompositionEnd?()
    }

    func focusEditor() { becomeFirstResponder() }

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
