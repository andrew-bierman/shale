import SwiftUI
import ShaleCore

#if os(macOS)
import AppKit

struct OutlineEditor: NSViewRepresentable {
    @Binding var text: String
    let token: UUID?
    let reveal: (UUID, (NSRange) -> Bool) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let view = OutlineTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.drawsBackground = false
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.textContainerInset = NSSize(width: 4, height: 8)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel("Markdown editor")
        view.string = text
        view.delegate = context.coordinator
        view.onReady = { [weak coordinator = context.coordinator, weak view] in
            if let view { coordinator?.scheduleReveal(in: view) }
        }
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? OutlineTextView else { return }
        context.coordinator.editor = self
        context.coordinator.refreshDocument(in: view)
        context.coordinator.scheduleReveal(in: view)
    }

    func makeCoordinator() -> Coordinator { Coordinator(editor: self) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var editor: OutlineEditor
        private var sync: EditorSourceSync
        private var revealScheduled = false

        init(editor: OutlineEditor) {
            self.editor = editor
            sync = EditorSourceSync(source: editor.text)
        }

        func refreshDocument(in view: OutlineTextView) {
            let document = editor.text
            if !view.hasMarkedText(), sync.acceptDocument(document) {
                view.reloadSource(document)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? OutlineTextView, !view.hasMarkedText() else { return }
            let document = editor.text
            switch sync.commit(editor: view.string, document: document) {
            case .unchanged: break
            case .publishEditor: editor.text = view.string
            case .reloadDocument: view.reloadSource(document)
            }
            scheduleReveal(in: view)
        }

        func scheduleReveal(in view: OutlineTextView) {
            guard editor.token != nil, !revealScheduled else { return }
            revealScheduled = true
            Task { [weak self, weak view] in
                guard let self else { return }
                revealScheduled = false
                guard let view, let token = editor.token,
                      view.window != nil, view.visibleRect.width > 0, view.visibleRect.height > 0,
                      !view.hasMarkedText(), view.string.hasSameUTF8(as: editor.text) else { return }
                editor.reveal(token) { range in
                    view.scrollRangeToVisible(range)
                    return true
                }
            }
        }
    }
}

final class OutlineTextView: NSTextView {
    var onReady: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onReady?()
    }

    override func unmarkText() {
        super.unmarkText()
        if let delegate = delegate as? OutlineEditor.Coordinator {
            delegate.textDidChange(Notification(name: NSText.didChangeNotification, object: self))
        }
    }

    fileprivate func reloadSource(_ source: String) {
        guard !string.hasSameUTF8(as: source) else { return }
        let selection = selectedRange()
        string = source
        setSelectedRange(clampedSelection(selection, in: source))
    }
}
#else
import UIKit

struct OutlineEditor: UIViewRepresentable {
    @Binding var text: String
    let token: UUID?
    let reveal: (UUID, (NSRange) -> Bool) -> Void

    func makeUIView(context: Context) -> OutlineTextView {
        let view = OutlineTextView()
        view.backgroundColor = .clear
        view.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 17, weight: .regular))
        view.adjustsFontForContentSizeCategory = true
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.accessibilityLabel = "Markdown editor"
        view.text = text
        view.delegate = context.coordinator
        view.onReady = { [weak coordinator = context.coordinator, weak view] in
            if let view { coordinator?.scheduleReveal(in: view) }
        }
        return view
    }

    func updateUIView(_ view: OutlineTextView, context: Context) {
        context.coordinator.editor = self
        context.coordinator.refreshDocument(in: view)
        context.coordinator.scheduleReveal(in: view)
    }

    func makeCoordinator() -> Coordinator { Coordinator(editor: self) }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var editor: OutlineEditor
        private var sync: EditorSourceSync
        private var revealScheduled = false

        init(editor: OutlineEditor) {
            self.editor = editor
            sync = EditorSourceSync(source: editor.text)
        }

        func refreshDocument(in view: OutlineTextView) {
            let document = editor.text
            if view.markedTextRange == nil, sync.acceptDocument(document) {
                view.reloadSource(document)
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard let view = textView as? OutlineTextView, view.markedTextRange == nil else { return }
            let document = editor.text
            switch sync.commit(editor: view.text, document: document) {
            case .unchanged: break
            case .publishEditor: editor.text = view.text
            case .reloadDocument: view.reloadSource(document)
            }
            scheduleReveal(in: view)
        }

        func scheduleReveal(in view: OutlineTextView) {
            guard editor.token != nil, !revealScheduled else { return }
            revealScheduled = true
            Task { [weak self, weak view] in
                guard let self else { return }
                revealScheduled = false
                guard let view, let token = editor.token,
                      view.window != nil, !view.bounds.isEmpty,
                      view.markedTextRange == nil, view.text.hasSameUTF8(as: editor.text) else { return }
                editor.reveal(token) { range in
                    view.scrollRangeToVisible(range)
                    return true
                }
            }
        }
    }
}

final class OutlineTextView: UITextView {
    var onReady: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onReady?()
    }

    override func unmarkText() {
        super.unmarkText()
        delegate?.textViewDidChange?(self)
    }

    fileprivate func reloadSource(_ source: String) {
        guard !text.hasSameUTF8(as: source) else { return }
        let selection = selectedRange
        text = source
        selectedRange = clampedSelection(selection, in: source)
    }
}
#endif

private func clampedSelection(_ selection: NSRange, in source: String) -> NSRange {
    let length = source.utf16.count
    let start = min(selection.location, length)
    return NSRange(location: start, length: min(selection.length, length - start))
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
