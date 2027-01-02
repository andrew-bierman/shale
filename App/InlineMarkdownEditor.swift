import SwiftUI
import ShaleCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// True when a collapsed caret moved between two offsets of the same text without
/// crossing a line break. `InlineMarkdownStyler` only uses the selection to decide
/// which lines are active, and its lines break on exactly these characters, so the
/// style runs are identical and a restyle can be skipped.
private func inlineCaretStaysOnLine(in source: String, from old: NSRange, to new: NSRange) -> Bool {
    guard old.length == 0, new.length == 0,
          old.location != NSNotFound, new.location != NSNotFound else { return false }
    let ns = source as NSString
    let lower = min(old.location, new.location)
    let upper = max(old.location, new.location)
    guard lower >= 0, upper <= ns.length else { return false }
    let between = NSRange(location: lower, length: upper - lower)
    return ns.rangeOfCharacter(from: CharacterSet.newlines, options: [], range: between).location == NSNotFound
}

@MainActor
final class InlineEditorAccess {
    #if os(macOS)
    fileprivate weak var view: InlineMacTextView?
    #else
    fileprivate weak var view: InlineMobileTextView?
    #endif
    // Lives here, not on the coordinator: the coordinator is recreated whenever the
    // editor is torn down, which would re-fire an already handled focus request.
    fileprivate var handledFocus: UUID?

    var isFocused: Bool {
        view?.editorFocused ?? false
    }

    func focusEditor() {
        view?.focusEditor()
    }

    func resignFocus() {
        view?.resignEditorFocus()
    }

    func applyFormat(_ action: MarkdownFormatAction) {
        view?.applyFormat(action)
    }

    func toggleFoldAtSelection() {
        #if os(macOS)
        view?.toggleFoldAtSelection()
        #endif
    }

    func foldAllCodeBlocks() {
        #if os(macOS)
        view?.foldAllCodeBlocks()
        #endif
    }

    func foldHeadingLevel(_ level: Int) {
        #if os(macOS)
        view?.foldHeadingLevel(level)
        #endif
    }

    func unfoldHeadingLevel(_ level: Int) {
        #if os(macOS)
        view?.unfoldHeadingLevel(level)
        #endif
    }

    func foldFrontmatterAndCallouts() {
        #if os(macOS)
        view?.foldFrontmatterAndCallouts()
        #endif
    }

    func unfoldAll() {
        #if os(macOS)
        view?.unfoldAll()
        #endif
    }
}

struct InlineFormatMenu: View {
    let access: InlineEditorAccess

    var body: some View {
        Menu {
            Menu("Heading", systemImage: "textformat.size") {
                Button("Heading 1") { access.applyFormat(.heading(1)) }
                Button("Heading 2") { access.applyFormat(.heading(2)) }
                Button("Heading 3") { access.applyFormat(.heading(3)) }
                Divider()
                Button("Plain Text") { access.applyFormat(.heading(0)) }
            }
            Section {
                formatButton("Bold", icon: "bold", action: .bold)
                formatButton("Italic", icon: "italic", action: .italic)
                formatButton("Strikethrough", icon: "strikethrough", action: .strikethrough)
                formatButton("Inline Code", icon: "chevron.left.forwardslash.chevron.right", action: .inlineCode)
                formatButton("Link", icon: "link", action: .link)
            }
            Section {
                formatButton("Quote", icon: "text.quote", action: .blockquote)
                formatButton("Bullet List", icon: "list.bullet", action: .bulletList)
                formatButton("Numbered List", icon: "list.number", action: .numberedList)
                formatButton("Task List", icon: "checklist", action: .taskList)
            }
        } label: {
            Label("Format", systemImage: "textformat")
        }
        .help("Format the selected text")
        .accessibilityIdentifier("shale.formatMenu")
    }

    private func formatButton(_ title: LocalizedStringKey, icon: String, action: MarkdownFormatAction) -> some View {
        Button(title, systemImage: icon) { access.applyFormat(action) }
    }
}

struct InlineEditorFooter: View {
    let text: String
    @Binding var showFormattingBar: Bool
    let isEditable: Bool

    private var stats: DocumentStats {
        DocumentStats.compute(text)
    }

    var body: some View {
        ShaleGlassContainer(spacing: 12) {
            HStack(spacing: 12) {
                Text("\(stats.words) words · \(stats.characters) chars")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                if isEditable {
                    Button {
                        showFormattingBar.toggle()
                    } label: {
                        Label(
                            showFormattingBar ? "Hide Format Menu" : "Show Format Menu",
                            systemImage: "textformat"
                        )
                        .labelStyle(.iconOnly)
                        #if os(iOS)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        #endif
                    }
                    .buttonStyle(.borderless)
                    .tint(showFormattingBar ? Color.accentColor : Color.secondary)
                    .help("Toggle Format Menu (⌥⌘T)")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .shaleGlassSurface(in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }
}

struct InlineEditorOptions: Equatable {
    var fontSize: CGFloat = 15
    var contentPadding: CGFloat = 24
    var maxReadingWidth: CGFloat? = nil
    var lineSpacing: CGFloat = 5
    var symbols = MarkdownSymbols.never
    var highlightCodeFences = true
    var autoLinkPastedURLs = true
    var isTransparent = false
}

#if os(macOS)
private final class InlineEditorScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    private var lastWidth: CGFloat = 0

    override func layout() {
        super.layout()
        let w = contentView.bounds.width
        if abs(w - lastWidth) > 0.5 {
            lastWidth = w
            onLayout?()
        }
    }
}

struct InlineMarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool
    let access: InlineEditorAccess
    let palette: EditorPalette
    let isDark: Bool
    let options: InlineEditorOptions
    let focusRequest: UUID?

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = InlineEditorScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false

        let editor = InlineMacTextView(frame: scroll.bounds)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.minSize = NSSize(width: 0, height: 0)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.isRichText = true
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.drawsBackground = false
        if #available(macOS 15.0, *) {
            editor.writingToolsBehavior = .complete
        }
        editor.setAccessibilityLabel("Inline Markdown Editor")
        editor.useFormattedGlyphs()
        editor.string = text
        editor.acceptText()
        editor.delegate = context.coordinator
        let coordinator = context.coordinator
        editor.onCompositionEnd = { [weak editor, weak coordinator] in
            if let editor { coordinator?.compositionEnded(in: editor) }
        }

        access.view = editor
        scroll.documentView = editor
        scroll.onLayout = { [weak editor] in
            editor?.updateInsetsForViewport()
        }
        editor.configure(palette: palette, isDark: isDark, options: options)
        editor.applyInlineStyling()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? InlineMacTextView else { return }
        access.view = editor
        editor.isEditable = isEditable
        editor.isSelectable = true
        context.coordinator.text = $text

        let savedScrollOrigin: NSPoint?
        if !editor.string.utf16.elementsEqual(text.utf16), !editor.hasMarkedText() {
            savedScrollOrigin = scroll.contentView.bounds.origin
            context.coordinator.isSyncing = true
            let selections = editor.selectedRanges
            editor.textStorage?.replaceCharacters(
                in: NSRange(location: 0, length: editor.string.utf16.count),
                with: text
            )
            // The editor's recorded undo ranges describe the replaced text. The undo
            // manager is shared with the window, so only drop the editor's own actions.
            if let storage = editor.textStorage {
                editor.undoManager?.removeAllActions(withTarget: storage)
            }
            editor.undoManager?.removeAllActions(withTarget: editor)
            let maxLen = text.utf16.count
            let clamped = selections.map { val -> NSValue in
                let r = val.rangeValue
                let loc = min(r.location, maxLen)
                let len = min(r.length, maxLen - loc)
                return NSValue(range: NSRange(location: loc, length: len))
            }
            editor.selectedRanges = clamped
            editor.acceptText()
            context.coordinator.isSyncing = false
        } else {
            savedScrollOrigin = nil
        }

        editor.configure(palette: palette, isDark: isDark, options: options)
        editor.applyInlineStyling()
        if let savedScrollOrigin {
            scroll.contentView.scroll(to: savedScrollOrigin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        if let focusRequest, access.handledFocus != focusRequest {
            let access = access
            Task { @MainActor [weak editor] in
                // Counts only once the editor has the cursor: a new document asks before its window is ready.
                editor?.focusEditor { access.handledFocus = focusRequest }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var isSyncing = false

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard !isSyncing, let editor = notification.object as? InlineMacTextView else { return }
            if editor.repairUncheckedEdit() { return }
            if !editor.hasMarkedText(), !editor.string.utf16.elementsEqual(text.wrappedValue.utf16) {
                text.wrappedValue = editor.string
            }
            editor.applyInlineStyling()
        }

        /// A composition committed without a text change (e.g. by clicking elsewhere)
        /// sends no `textDidChange`, so push the committed text to the binding here.
        func compositionEnded(in editor: InlineMacTextView) {
            guard !isSyncing, !editor.hasMarkedText() else { return }
            if editor.repairUncheckedEdit() { return }
            if !editor.string.utf16.elementsEqual(text.wrappedValue.utf16) {
                text.wrappedValue = editor.string
            }
            Task { @MainActor [weak editor] in
                editor?.applyInlineStyling()
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isSyncing, let editor = notification.object as? InlineMacTextView else { return }
            editor.applyInlineStyling()
            editor.updateTypingAttributes()
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard !isSyncing, let editor = textView as? InlineMacTextView, let replacementString else { return true }
            return editor.allowsPlainEdit(in: range, replacement: replacementString)
        }

        func textView(
            _ textView: NSTextView, willChangeSelectionFromCharacterRanges old: [NSValue],
            toCharacterRanges new: [NSValue]
        ) -> [NSValue] {
            guard !isSyncing, let editor = textView as? InlineMacTextView else { return new }
            return editor.restingSelections(new, from: old.first?.rangeValue.location ?? 0)
        }
    }
}

final class InlineMacTextView: NSTextView {
    private var palette: EditorPalette?
    private var isDark = false
    private var options = InlineEditorOptions()
    private var isApplyingStyling = false
    private var lastStyledSource: String = ""
    private var lastStyledSelection: NSRange = NSRange(location: NSNotFound, length: 0)
    private var lastStyledPalette: EditorPalette?
    private var lastStyledOptions: InlineEditorOptions?
    private var highlightTask: Task<Void, Never>?
    private let highlighter = CodeFenceHighlighter()
    private var foldedStartLines: Set<Int> = []
    private let formatted = FormattedInlineEditing()
    private var isMakingEdit = false
    private var isComposing = false
    private var isYanking = false
    private var isMovingThroughSymbols = false
    private var hasFocus = false
    /// Styling waits for the mouse button: a table that turned into text under the pointer would
    /// make a click select text.
    private var isTrackingMouse = false
    private var lastStyledFocus = false

    var onCompositionEnd: (() -> Void)?

    var editorFocused: Bool { window?.firstResponder === self }

    override func unmarkText() {
        // AppKit also sends this with nothing marked; only a real composition end may
        // push the editor text, or a stale editor could overwrite an external change.
        let wasComposing = hasMarkedText()
        super.unmarkText()
        if wasComposing { onCompositionEnd?() }
    }

    private var waitingForKeyWindow: (() -> Void)?

    /// Takes the cursor now, or when the window is in front: a window that is still opening picks
    /// its own first responder.
    func focusEditor(then done: @escaping () -> Void = {}) {
        waitingForKeyWindow = nil
        guard let window, window.isKeyWindow else {
            waitingForKeyWindow = done
            return
        }
        if window.makeFirstResponder(self) { done() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: window
        )
        windowDidBecomeKey()
    }

    @objc private func windowDidBecomeKey() {
        guard let done = waitingForKeyWindow else { return }
        Task { @MainActor [weak self] in self?.focusEditor(then: done) }
    }

    func resignEditorFocus() {
        if editorFocused { window?.makeFirstResponder(nil) }
    }

    func configure(palette: EditorPalette, isDark: Bool, options: InlineEditorOptions) {
        let changed = self.palette != palette || self.isDark != isDark || self.options != options
        self.palette = palette
        self.isDark = isDark
        self.options = options
        updateInsetsForViewport()
        guard changed else { return }
        drawsBackground = false
        backgroundColor = .clear
        enclosingScrollView?.drawsBackground = false
        enclosingScrollView?.backgroundColor = .clear
        enclosingScrollView?.contentView.drawsBackground = false
        insertionPointColor = palette.accent
        selectedTextAttributes = [
            .backgroundColor: palette.selection,
            .foregroundColor: palette.selectionText,
        ]
    }

    func updateInsetsForViewport() {
        let minPad = options.contentPadding
        let width = enclosingScrollView?.contentView.bounds.width ?? bounds.width
        let horizontal = EditorReadingLayout.horizontalInset(
            viewportWidth: width,
            contentPadding: minPad,
            maxContentWidth: options.maxReadingWidth
        )
        let target = NSSize(width: horizontal, height: minPad)
        if textContainerInset != target {
            textContainerInset = target
        }
    }

    override func paste(_ sender: Any?) {
        guard isEditable,
              options.autoLinkPastedURLs,
              let pasted = NSPasteboard.general.string(forType: .string),
              let edit = MarkdownFormatter.pasteURL(pasted, into: string, selection: selectedRange()) else {
            pasteAsPlainText(sender)
            return
        }
        if hidesSymbols {
            guard let result = FormattedEditing.setLink(
                pasted, in: formatted.document(for: string), selection: selectedRange()
            ) else { return pasteAsPlainText(sender) }
            return apply(result)
        }
        applyMarkdownEdit(edit)
    }

    override func mouseDown(with event: NSEvent) {
        var tableOffset: Int?
        if isEditable, event.clickCount == 1,
           let layout = layoutManager, let container = textContainer {
            let point = convert(event.locationInWindow, from: nil)
            let containerPoint = NSPoint(
                x: point.x - textContainerOrigin.x,
                y: point.y - textContainerOrigin.y
            )
            if event.modifierFlags.isDisjoint(with: [.shift, .command]) {
                tableOffset = (layout as? InlineLayoutManager)?.tableOffset(at: containerPoint)
            }
            var fraction: CGFloat = 0
            let index = layout.characterIndex(
                for: containerPoint,
                in: container,
                fractionOfDistanceBetweenInsertionPoints: &fraction
            )
            // A toggleable checkbox is `[`, state, `]` containing the click, so its `[`
            // is at most two characters back; skip the full styling pass otherwise.
            let probeStart = max(0, index - 2)
            if index < string.utf16.count,
               (string as NSString)
                .substring(with: NSRange(location: probeStart, length: index - probeStart + 1))
                .contains("[") {
                let runs = InlineMarkdownStyler.styleRuns(in: string, activeSelection: selectedRange())
                if let boxRun = runs.first(where: {
                    if case .taskCheckbox = $0.kind {
                        return NSLocationInRange(index, $0.range)
                    }
                    return false
                }) {
                    let boxText = (string as NSString).substring(with: boxRun.range)
                    if boxRun.range.length == 3, boxText.hasPrefix("["), boxText.hasSuffix("]") {
                        let stateRange = NSRange(location: boxRun.range.location + 1, length: 1)
                        let currentChar = (string as NSString).substring(with: stateRange)
                        let replacement = (currentChar == "x" || currentChar == "X") ? " " : "x"
                        let edit = MarkdownEdit(
                            range: stateRange,
                            replacement: replacement,
                            caret: selectedRange().location
                        )
                        applyMarkdownEdit(edit)
                        return
                    }
                }
            }
        }
        let previous = selectedRange().location
        isTrackingMouse = hidesSymbols
        super.mouseDown(with: event)
        isTrackingMouse = false
        if let tableOffset, selectedRange().length == 0 {
            setSelectedRange(NSRange(location: tableOffset, length: 0))
        } else {
            settleCursor(from: previous)
        }
        applyInlineStyling()
    }

    // MARK: - Hidden Markdown symbols

    private var hidesSymbols: Bool { options.symbols == .never }

    func useFormattedGlyphs() {
        guard let layoutManager, let textContainer else { return }
        let blocks = InlineLayoutManager()
        blocks.allowsNonContiguousLayout = layoutManager.allowsNonContiguousLayout
        textContainer.replaceLayoutManager(blocks)
        blocks.delegate = formatted.glyphs
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { focusChanged(to: true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { focusChanged(to: false) }
        return accepted
    }

    /// A table shows its plain text only while the cursor is in it. Waits a moment, so that the
    /// click that brought the focus lands on what was on screen.
    private func focusChanged(to focused: Bool) {
        hasFocus = focused
        Task { @MainActor [weak self] in self?.applyInlineStyling() }
    }

    /// Whether AppKit may make this edit itself. When not, the edit that suits the hidden symbols
    /// has been made in its place.
    func allowsPlainEdit(in range: NSRange, replacement: String) -> Bool {
        guard hidesSymbols, !isMakingEdit, !isComposing, !hasMarkedText(),
              undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return true }
        let selection = selectedRange()
        var replacement = replacement
        if isYanking {
            replacement = formatted.killed(replacement)
        } else if replacement.isEmpty {
            formatted.noteDeletion(of: range, in: string)
        }
        guard let result = FormattedEditing.replace(
            range, with: replacement, in: formatted.document(for: string), selection: selection,
            typingStyles: formatted.typingStyles(at: selection)
        ) else {
            if isYanking {
                applyMarkdownEdit(MarkdownEdit(
                    range: range, replacement: replacement, caret: range.location + replacement.utf16.count
                ))
                return false
            }
            formatted.allow(range, replacement: replacement, in: string)
            return true
        }
        apply(result)
        return false
    }

    /// Control-Y puts back what Control-K took, which AppKit keeps with any half symbols in it.
    override func yank(_ sender: Any?) {
        isYanking = true
        defer { isYanking = false }
        super.yank(sender)
    }

    /// The text is as the document has it.
    func acceptText() { formatted.accept(string) }

    /// Puts right a change that came some other way than through `allowsPlainEdit`, such as text
    /// composed with an input method. Undo takes back the change and this together.
    func repairUncheckedEdit() -> Bool {
        guard hidesSymbols else {
            acceptText()
            return false
        }
        guard !isMakingEdit, !hasMarkedText() else { return false }
        let isUndo = undoManager?.isUndoing == true || undoManager?.isRedoing == true
        guard !isUndo, let result = formatted.repair(string) else {
            acceptText()
            return false
        }
        apply(result)
        return true
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if !hasMarkedText() { formatted.startComposing(at: self.selectedRange()) }
        isComposing = true
        defer { isComposing = false }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    private func apply(_ result: FormattedEditing.Result) {
        if let edit = result.edit {
            // Only moves the cursor, which is nothing to undo.
            if edit.range.length == 0, edit.replacement.isEmpty {
                setSelectedRange(edit.selection)
            } else {
                applyMarkdownEdit(edit)
            }
        }
        formatted.setTypingStyles(result.typingStyles, at: selectedRange().location)
    }

    /// An edit in several places at once cannot be made around hidden symbols, so there is one
    /// selection while they are hidden.
    func restingSelections(_ ranges: [NSValue], from origin: Int) -> [NSValue] {
        guard hidesSymbols, let first = ranges.first else { return ranges }
        return [NSValue(range: restingSelection(first.rangeValue, from: origin))]
    }

    private func restingSelection(_ range: NSRange, from origin: Int) -> NSRange {
        guard hidesSymbols, !isMovingThroughSymbols, !hasMarkedText(), range.location != NSNotFound,
              NSMaxRange(range) <= string.utf16.count else { return range }
        return formatted.document(for: string).restingSelection(range, from: origin)
    }

    /// Text being composed is not styled until it is committed, so it must not take the look of a
    /// hidden symbol beside it.
    func updateTypingAttributes() {
        guard hidesSymbols, !hasMarkedText(), let storage = textStorage, let palette else { return }
        typingAttributes = formatted.typingAttributes(in: storage, at: selectedRange().location, base: [
            .font: NSFont.systemFont(ofSize: options.fontSize), .foregroundColor: palette.text,
        ])
    }

    private func settleCursor(from origin: Int) {
        let selection = selectedRange()
        guard hidesSymbols, selection.length == 0, !hasMarkedText() else { return }
        let offset = formatted.document(for: string).cursorOffset(selection.location, from: origin)
        if offset != selection.location { setSelectedRange(NSRange(location: offset, length: 0)) }
    }

    /// Repeats a cursor movement until the cursor has moved on screen, past any hidden symbols.
    private func move(_ movement: (Any?) -> Void, _ sender: Any?) {
        guard hidesSymbols, !hasMarkedText() else { return movement(sender) }
        let document = formatted.document(for: string)
        let start = selectedRange()
        var previous = start
        isMovingThroughSymbols = true
        repeat {
            previous = selectedRange()
            movement(sender)
        } while selectedRange() != previous
            && document.looksSame(start.location, selectedRange().location)
            && document.looksSame(NSMaxRange(start), NSMaxRange(selectedRange()))
        isMovingThroughSymbols = false
        let end = selectedRange()
        if end.length == 0 {
            settleCursor(from: start.location)
        } else {
            let resting = restingSelection(end, from: start.location)
            if resting != end { setSelectedRange(resting, affinity: selectionAffinity, stillSelecting: false) }
        }
    }

    override func moveLeft(_ sender: Any?) { move(super.moveLeft, sender) }
    override func moveRight(_ sender: Any?) { move(super.moveRight, sender) }
    override func moveBackward(_ sender: Any?) { move(super.moveBackward, sender) }
    override func moveForward(_ sender: Any?) { move(super.moveForward, sender) }
    override func moveWordLeft(_ sender: Any?) { move(super.moveWordLeft, sender) }
    override func moveWordRight(_ sender: Any?) { move(super.moveWordRight, sender) }
    override func moveWordBackward(_ sender: Any?) { move(super.moveWordBackward, sender) }
    override func moveWordForward(_ sender: Any?) { move(super.moveWordForward, sender) }
    override func moveLeftAndModifySelection(_ sender: Any?) { move(super.moveLeftAndModifySelection, sender) }
    override func moveRightAndModifySelection(_ sender: Any?) { move(super.moveRightAndModifySelection, sender) }
    override func moveBackwardAndModifySelection(_ sender: Any?) { move(super.moveBackwardAndModifySelection, sender) }
    override func moveForwardAndModifySelection(_ sender: Any?) { move(super.moveForwardAndModifySelection, sender) }
    override func moveWordLeftAndModifySelection(_ sender: Any?) { move(super.moveWordLeftAndModifySelection, sender) }
    override func moveWordRightAndModifySelection(_ sender: Any?) { move(super.moveWordRightAndModifySelection, sender) }
    override func moveWordBackwardAndModifySelection(_ sender: Any?) { move(super.moveWordBackwardAndModifySelection, sender) }
    override func moveWordForwardAndModifySelection(_ sender: Any?) { move(super.moveWordForwardAndModifySelection, sender) }

    override func transpose(_ sender: Any?) {
        guard hidesSymbols, isEditable, !hasMarkedText(), selectedRange().length == 0 else { return super.transpose(sender) }
        let document = formatted.document(for: string)
        if let result = FormattedEditing.transpose(at: selectedRange().location, in: document) { apply(result) }
    }

    /// Copies, cuts and drags Markdown, not text with invisible characters in it.
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard hidesSymbols, selectedRange().length > 0 else { return super.writeSelection(to: pboard, types: types) }
        pboard.declareTypes([.string], owner: nil)
        return pboard.setString(
            FormattedEditing.markdown(in: selectedRange(), of: formatted.document(for: string)), forType: .string
        )
    }

    private func setLink(_ address: String, selection: NSRange, in document: FormattedDocument) {
        if let result = FormattedEditing.setLink(address, in: document, selection: selection) { apply(result) }
    }

    private func editLink() {
        guard let window else { return }
        let document = formatted.document(for: string)
        let selection = selectedRange()
        let address = FormattedEditing.linkAddress(in: document, selection: selection)
        let alert = NSAlert()
        alert.messageText = address == nil ? String(localized: "Add Link") : String(localized: "Edit Link")
        let field = NSTextField(string: address ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        field.placeholderString = "https://example.com"
        field.setAccessibilityLabel(String(localized: "Link address"))
        alert.accessoryView = field
        alert.addButton(withTitle: address == nil ? String(localized: "Add") : String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if address != nil { alert.addButton(withTitle: String(localized: "Remove Link")) }
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response != .alertSecondButtonReturn, self.string.isSameText(as: document.source) else { return }
            let address = response == .alertThirdButtonReturn ? "" : field.stringValue
            self.setLink(address, selection: selection, in: document)
            self.focusEditor()
        }
    }

    func applyFormat(_ action: MarkdownFormatAction) {
        guard isEditable, !hasMarkedText() else { return }
        if hidesSymbols {
            if action == .link { return editLink() }
            if let style = InlineTextStyle(action) {
                let selection = selectedRange()
                guard let result = FormattedEditing.toggle(
                    style, in: formatted.document(for: string), selection: selection,
                    typingStyles: formatted.typingStyles(at: selection)
                ) else { return NSSound.beep() }
                return apply(result)
            }
            if let result = FormattedEditing.format(
                action, in: formatted.document(for: string), selection: selectedRange()
            ) { apply(result) }
            return
        }
        let edit = MarkdownFormatter.apply(action, to: string, selection: selectedRange())
        applyMarkdownEdit(edit)
    }

    private func applyMarkdownEdit(_ edit: MarkdownEdit) {
        let ns = string as NSString
        guard edit.range.location >= 0, NSMaxRange(edit.range) <= ns.length else { return }
        isMakingEdit = true
        defer { isMakingEdit = false }
        if shouldChangeText(in: edit.range, replacementString: edit.replacement) {
            textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            acceptText()
            setSelectedRange(edit.selection)
            didChangeText()
        }
    }

    func toggleFoldAtSelection() {
        let updated = EditorFolding.toggleFold(at: selectedRange().location, in: string, folded: foldedStartLines)
        guard updated != foldedStartLines else { return }
        foldedStartLines = updated
        let visible = EditorFolding.visibleOffset(for: selectedRange().location, in: string, folded: foldedStartLines)
        if visible != selectedRange().location {
            setSelectedRange(NSRange(location: visible, length: 0))
        }
        applyInlineStyling(force: true)
    }

    func foldAllCodeBlocks() {
        let lines = EditorFolding.codeFenceStartLines(in: string)
        guard !lines.isEmpty else { return }
        foldedStartLines.formUnion(lines)
        applyInlineStyling(force: true)
    }

    func foldHeadingLevel(_ level: Int) {
        let updated = EditorFolding.foldHeadingLevel(level, in: string, folded: foldedStartLines)
        guard updated != foldedStartLines else { return }
        foldedStartLines = updated
        applyInlineStyling(force: true)
    }

    func unfoldHeadingLevel(_ level: Int) {
        let updated = EditorFolding.unfoldHeadingLevel(level, in: string, folded: foldedStartLines)
        guard updated != foldedStartLines else { return }
        foldedStartLines = updated
        applyInlineStyling(force: true)
    }

    func foldFrontmatterAndCallouts() {
        var targets = EditorFolding.calloutStartLines(in: string)
        if let frontmatterLine = EditorFolding.frontmatterStartLine(in: string) {
            targets.insert(frontmatterLine)
        }
        guard !targets.isEmpty else { return }
        foldedStartLines.formUnion(targets)
        applyInlineStyling(force: true)
    }

    func serializedFoldState() -> String {
        EditorFolding.serializeFoldedLines(foldedStartLines)
    }

    func restoreFoldState(_ encoded: String) {
        foldedStartLines = EditorFolding.deserializeFoldedLines(encoded, validIn: string)
        applyInlineStyling(force: true)
    }

    func unfoldAll() {
        guard !foldedStartLines.isEmpty else { return }
        foldedStartLines.removeAll()
        applyInlineStyling(force: true)
    }

    func applyInlineStyling(force: Bool = false) {
        guard !isApplyingStyling, !isTrackingMouse, !hasMarkedText(), let storage = textStorage, let palette else { return }
        let source = string
        let selection = selectedRange()
        if !force && hasFocus == lastStyledFocus && source.isSameText(as: lastStyledSource) && palette == lastStyledPalette && options == lastStyledOptions {
            if selection == lastStyledSelection { return }
            // Only the symbols of the active line, or a block that opens around the cursor, depend on
            // where the cursor is. Restyling for nothing also moves the text under iOS's edit menu,
            // which can crash.
            if options.symbols == .always
                || options.symbols == .never && formatted.opensSameBlock(lastStyledSelection, selection, in: source)
                || inlineCaretStaysOnLine(in: source, from: lastStyledSelection, to: selection) {
                lastStyledSelection = selection
                return
            }
        }
        isApplyingStyling = true
        defer { isApplyingStyling = false }

        if !source.isSameText(as: lastStyledSource) {
            // Folds are kept by line number, so an edit above one has to carry it along.
            foldedStartLines = EditorFolding.remapStartLines(foldedStartLines, from: lastStyledSource, to: source)
        }
        lastStyledFocus = hasFocus
        lastStyledSource = source
        lastStyledSelection = selection
        lastStyledPalette = palette
        lastStyledOptions = options

        let fullRange = NSRange(location: 0, length: storage.length)
        guard fullRange.length > 0 else { return }

        let baseSize = options.fontSize
        let baseFont = NSFont.systemFont(ofSize: baseSize, weight: .regular)
        let baseParagraph = NSMutableParagraphStyle()
        baseParagraph.lineSpacing = options.lineSpacing
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: selection)

        storage.beginEditing()
        storage.setAttributes([
            .font: baseFont,
            .foregroundColor: palette.text,
            .paragraphStyle: baseParagraph,
        ], range: fullRange)

        for run in runs {
            guard run.range.location >= 0, NSMaxRange(run.range) <= storage.length, run.range.length > 0 else {
                continue
            }
            switch run.kind {
            case .heading(let level):
                let size = FormattedInlineEditing.headingSize(level: level, base: baseSize)
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size, weight: .bold), range: run.range)
            case .bold:
                addFontTrait(.bold, to: storage, range: run.range)
            case .italic:
                addFontTrait(.italic, to: storage, range: run.range)
            case .strikethrough:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: run.range)
            case .inlineCode:
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: max(11, baseSize - 1.5), weight: .regular),
                    .backgroundColor: palette.accent.withAlphaComponent(0.10),
                ], range: run.range)
            case .codeFence:
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: max(11, baseSize - 2), weight: .regular),
                    .backgroundColor: palette.text.withAlphaComponent(0.06),
                ], range: run.range)
            case .blockquote:
                let para = NSMutableParagraphStyle()
                para.headIndent = 14
                para.firstLineHeadIndent = 14
                para.lineSpacing = options.lineSpacing
                storage.addAttributes([
                    .foregroundColor: palette.text.withAlphaComponent(0.75),
                    .paragraphStyle: para,
                ], range: run.range)
            case .link:
                storage.addAttributes([
                    .foregroundColor: palette.accent,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                ], range: run.range)
            case .listMarker:
                storage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.55), range: run.range)
            case .taskCheckbox(let checked):
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: max(11, baseSize - 1), weight: .medium),
                    .foregroundColor: palette.text.withAlphaComponent(checked ? 0.85 : 0.55),
                ], range: run.range)
            case .horizontalRule:
                storage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.35), range: run.range)
            case .tableHeader:
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: max(11, baseSize - 1.5), weight: .bold),
                    .backgroundColor: palette.text.withAlphaComponent(0.06),
                ], range: run.range)
            case .tableDelimiter:
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: max(11, baseSize - 1.5), weight: .regular),
                    .foregroundColor: palette.text.withAlphaComponent(0.45),
                ], range: run.range)
            case .tableRow:
                storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: max(11, baseSize - 1.5), weight: .regular), range: run.range)
            case .tablePipe:
                storage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.35), range: run.range)
            case .syntaxMarker(let hidden):
                if hidden && options.symbols == .activeLine {
                    storage.addAttributes([
                        .font: NSFont.systemFont(ofSize: 0.01),
                        .foregroundColor: NSColor.clear,
                    ], range: run.range)
                } else {
                    storage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.45), range: run.range)
                }
            }
        }
        if options.symbols == .never {
            formatted.style(
                storage, source: source, cursor: hasFocus ? selection : nil, options: options, palette: palette
            )
        }
        applyFoldStyling(in: source, storage: storage, palette: palette)
        storage.endEditing()
        if options.highlightCodeFences {
            scheduleCodeFenceHighlighting(for: source)
        } else {
            highlightTask?.cancel()
        }
    }

    private func applyFoldStyling(in source: String, storage: NSTextStorage, palette: EditorPalette) {
        guard !foldedStartLines.isEmpty else { return }
        let collapsedParagraph = NSMutableParagraphStyle()
        collapsedParagraph.maximumLineHeight = 0.01
        collapsedParagraph.minimumLineHeight = 0.0
        collapsedParagraph.lineSpacing = 0
        collapsedParagraph.paragraphSpacing = 0
        collapsedParagraph.paragraphSpacingBefore = 0

        for region in EditorFolding.regions(in: source) where foldedStartLines.contains(region.startLine) {
            if region.headerRange.location >= 0, NSMaxRange(region.headerRange) <= storage.length {
                storage.addAttribute(.backgroundColor, value: palette.accent.withAlphaComponent(0.12), range: region.headerRange)
            }
            if region.bodyRange.length > 0, region.bodyRange.location >= 0, NSMaxRange(region.bodyRange) <= storage.length {
                storage.removeAttribute(.inlineDecoration, range: region.bodyRange)
                storage.removeAttribute(.inlineTableRow, range: region.bodyRange)
                storage.addAttributes([
                    .font: NSFont.systemFont(ofSize: 0.01),
                    .foregroundColor: NSColor.clear,
                    .backgroundColor: NSColor.clear,
                    .paragraphStyle: collapsedParagraph,
                ], range: region.bodyRange)
            }
        }
    }

    private func isRangeFolded(_ range: NSRange, in source: String) -> Bool {
        EditorFolding.isRangeFolded(range, in: source, folded: foldedStartLines)
    }

    private func scheduleCodeFenceHighlighting(for source: String) {
        highlightTask?.cancel()
        let blocks = InlineMarkdownStyler.codeFenceBlocks(in: source)
        guard !blocks.isEmpty else { return }
        let appearance: CodeFenceHighlighter.Appearance = isDark ? .dark : .light
        let highlighter = self.highlighter
        highlightTask = Task { @MainActor [weak self] in
            let results = await highlightCodeFenceBlocks(blocks, using: highlighter, appearance: appearance)
            guard !Task.isCancelled, !results.isEmpty,
                  let self, self.string == source, !self.hasMarkedText(),
                  let storage = self.textStorage else { return }
            let foldedBodyRanges = EditorFolding.foldedBodyRanges(in: source, folded: self.foldedStartLines)
            self.isApplyingStyling = true
            defer { self.isApplyingStyling = false }
            storage.beginEditing()
            for (bodyRange, styled) in results {
                let isFolded = foldedBodyRanges.contains { NSIntersectionRange($0, bodyRange).length > 0 }
                guard bodyRange.location >= 0, NSMaxRange(bodyRange) <= storage.length, !isFolded else { continue }
                var utf16Offset = bodyRange.location
                for run in styled.runs {
                    let len = styled[run.range].characters.reduce(0) { $0 + $1.utf16.count }
                    guard len > 0, utf16Offset + len <= NSMaxRange(bodyRange) else {
                        utf16Offset += len
                        continue
                    }
                    if let color = run.foregroundColor {
                        storage.addAttribute(
                            .foregroundColor,
                            value: NSColor(color),
                            range: NSRange(location: utf16Offset, length: len)
                        )
                    }
                    utf16Offset += len
                }
            }
            storage.endEditing()
        }
    }

    private func addFontTrait(_ trait: NSFontDescriptor.SymbolicTraits, to storage: NSTextStorage, range: NSRange) {
        storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let current = (value as? NSFont) ?? NSFont.systemFont(ofSize: 15, weight: .regular)
            var traits = current.fontDescriptor.symbolicTraits
            traits.insert(trait)
            let descriptor = current.fontDescriptor.withSymbolicTraits(traits)
            if let updated = NSFont(descriptor: descriptor, size: current.pointSize) {
                storage.addAttribute(.font, value: updated, range: subrange)
            }
        }
    }
}
#else
struct InlineMarkdownEditor: UIViewRepresentable {
    @Binding var text: String
    let isEditable: Bool
    let access: InlineEditorAccess
    let palette: EditorPalette
    let isDark: Bool
    let options: InlineEditorOptions
    let focusRequest: UUID?

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeUIView(context: Context) -> InlineMobileTextView {
        let editor = InlineMobileTextView(textKit1Frame: .zero, layout: InlineLayoutManager())
        editor.backgroundColor = .clear
        editor.alwaysBounceVertical = true
        editor.keyboardDismissMode = .interactive
        editor.smartQuotesType = .no
        editor.smartDashesType = .no
        editor.smartInsertDeleteType = .no
        if #available(iOS 18.0, *) {
            editor.writingToolsBehavior = .complete
        }
        editor.accessibilityLabel = "Inline Markdown Editor"
        editor.useFormattedGlyphs()
        editor.text = text
        editor.acceptText()
        editor.delegate = context.coordinator
        let coordinator = context.coordinator
        editor.onCompositionEnd = { [weak editor, weak coordinator] in
            if let editor { coordinator?.compositionEnded(in: editor) }
        }
        access.view = editor
        editor.configure(palette: palette, isDark: isDark, options: options)
        editor.applyInlineStyling()
        return editor
    }

    func updateUIView(_ editor: InlineMobileTextView, context: Context) {
        access.view = editor
        editor.isEditable = isEditable
        context.coordinator.text = $text

        if !editor.text.utf16.elementsEqual(text.utf16), editor.markedTextRange == nil {
            context.coordinator.isSyncing = true
            let prev = editor.selectedRange
            editor.textStorage.replaceCharacters(
                in: NSRange(location: 0, length: editor.text.utf16.count),
                with: text
            )
            // The text view's own undo stack now describes a buffer that is gone.
            editor.undoManager?.removeAllActions()
            let maxLen = text.utf16.count
            let loc = min(prev.location, maxLen)
            editor.selectedRange = NSRange(location: loc, length: min(prev.length, maxLen - loc))
            editor.acceptText()
            context.coordinator.isSyncing = false
        }

        editor.configure(palette: palette, isDark: isDark, options: options)
        editor.applyInlineStyling()

        if let focusRequest, access.handledFocus != focusRequest {
            let access = access
            Task { @MainActor [weak editor] in
                // Counts only once the editor has the cursor: a new document asks before its window is ready.
                editor?.focusEditor { access.handledFocus = focusRequest }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        var isSyncing = false

        init(text: Binding<String>) {
            self.text = text
        }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? InlineMobileTextView).map { InlineMobileTextView.probe("didChange \($0.probeState)") }
            guard !isSyncing, let editor = textView as? InlineMobileTextView else { return }
            if editor.repairUncheckedEdit() { return }
            if editor.markedTextRange == nil, !editor.text.utf16.elementsEqual(text.wrappedValue.utf16) {
                text.wrappedValue = editor.text
            }
            editor.applyInlineStyling()
        }

        /// A composition committed without a text change (e.g. by tapping elsewhere)
        /// sends no `textViewDidChange`, so push the committed text to the binding here.
        func compositionEnded(in editor: InlineMobileTextView) {
            guard !isSyncing, editor.markedTextRange == nil else { return }
            if editor.repairUncheckedEdit() { return }
            if !editor.text.utf16.elementsEqual(text.wrappedValue.utf16) {
                text.wrappedValue = editor.text
            }
            Task { @MainActor [weak editor] in
                editor?.applyInlineStyling()
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isSyncing, let editor = textView as? InlineMobileTextView else { return }
            editor.restSelection()
            editor.applyInlineStyling()
            editor.updateTypingAttributes()
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            InlineMobileTextView.probe("shouldChange \(range) \(text.debugDescription)")
            guard !isSyncing, let editor = textView as? InlineMobileTextView else { return true }
            return editor.allowsPlainEdit(in: range, replacement: text)
        }
    }
}

/// Claims a tap only when it lands on a checkbox or a drawn table, so that every other tap places
/// the cursor.
private final class BlockTapDelegate: NSObject, UIGestureRecognizerDelegate {
    var shouldBegin: (CGPoint) -> Bool = { _ in false }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        shouldBegin(touch.location(in: recognizer.view))
    }

    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool { other is UITapGestureRecognizer }
}

private extension UIViewController {
    var topmostPresented: UIViewController { presentedViewController?.topmostPresented ?? self }
}

final class InlineMobileTextView: UITextView, UITextPasteDelegate, UITextDragDelegate {
    static let probePath = ProcessInfo.processInfo.environment["PROBE_LOG"]
    static func probe(_ line: String) {
        guard let path = probePath else { return }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        file.seekToEndOfFile(); file.write(Data((line + "\n").utf8)); try? file.close()
    }
    var probeState: String {
        guard let u = undoManager else { return "undo=nil first=\(isFirstResponder)" }
        return "undo=\(ObjectIdentifier(u).hashValue % 10000) can=\(u.canUndo) level=\(u.groupingLevel) enabled=\(u.isUndoRegistrationEnabled) first=\(isFirstResponder) sel=\(selectedRange)"
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        Self.probe("presses \(presses.compactMap { $0.key?.charactersIgnoringModifiers })"); super.pressesBegan(presses, with: event)
    }
    private func probeWatch() {
        Task { @MainActor [weak self] in
            var undone = false
            let started = Date()
            while let self {
                try? await Task.sleep(for: .seconds(1))
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                let windows = scenes.flatMap(\.windows).map { "\(type(of: $0))\($0.isKeyWindow ? "*" : "")" }
                var top = self.window?.rootViewController; while let next = top?.presentedViewController { top = next }
                Self.probe("state t=\(Int(Date().timeIntervalSince(started))) \(self.probeState) windows=\(windows) top=\(top.map { String(describing: type(of: $0)) } ?? "-") len=\(self.text.utf16.count)")
                if let path = Self.probePath, !undone, FileManager.default.fileExists(atPath: path + ".undo") {
                    undone = true
                    self.undoManager?.undo()
                    Self.probe("CALLED undo() -> \(self.text.debugDescription)")
                }
            }
        }
    }
    func probeStart() {
        probeWatch()
        for name in ["NSUndoManagerDidOpenUndoGroupNotification", "NSUndoManagerDidCloseUndoGroupNotification", "NSUndoManagerDidUndoChangeNotification", "NSUndoManagerCheckpointNotification"] {
            NotificationCenter.default.addObserver(forName: Notification.Name(name), object: nil, queue: nil) { n in
                let id = ObjectIdentifier(n.object as AnyObject).hashValue % 10000
                MainActor.assumeIsolated { Self.probe("  note \(name) \(id)") }
            }
        }
        NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: textStorage, queue: nil) { [weak self] n in
            MainActor.assumeIsolated {
                guard let self, self.textStorage.editedMask.contains(.editedCharacters) else { return }
                Self.probe("EDIT range=\(self.textStorage.editedRange) delta=\(self.textStorage.changeInLength) \(self.probeState)\n" + Thread.callStackSymbols.prefix(45).joined(separator: "\n"))
            }
        }
    }
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        ProcessInfo.processInfo.environment["PROBE_NO_MENU"] != "1" && super.canPerformAction(action, withSender: sender)
    }
    private var palette: EditorPalette?
    private var isDark = false
    private var options = InlineEditorOptions()
    private var isApplyingStyling = false
    private var lastStyledSource: String = ""
    private var lastStyledSelection: NSRange = NSRange(location: NSNotFound, length: 0)
    private var lastStyledPalette: EditorPalette?
    private var lastStyledOptions: InlineEditorOptions?
    private var highlightTask: Task<Void, Never>?
    private let highlighter = CodeFenceHighlighter()
    private var lastLayoutWidth: CGFloat = 0
    private let formatted = FormattedInlineEditing()
    private var isMakingEdit = false
    private let blockTaps = BlockTapDelegate()
    private var isComposing = false
    private var selectionAnchor = 0
    private var restedOffset = 0
    private var lastStyledFocus = false

    var onCompositionEnd: (() -> Void)?

    var editorFocused: Bool { isFirstResponder }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width - lastLayoutWidth) > 0.5 else { return }
        lastLayoutWidth = bounds.width
        updateInsetsForViewport()
    }

    override func unmarkText() {
        // Only a real composition end may push the editor text; otherwise a stale
        // editor could overwrite an external change that has not been synced yet.
        let wasComposing = markedTextRange != nil
        super.unmarkText()
        if wasComposing { onCompositionEnd?() }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { focusChanged() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { focusChanged() }
        return accepted
    }

    /// A table shows its plain text only while the cursor is in it. Waits a moment, so that the
    /// tap that brought the focus lands on what was on screen.
    private func focusChanged() {
        Task { @MainActor [weak self] in self?.applyInlineStyling() }
    }

    private var waitingForWindow: (() -> Void)?

    /// Takes the cursor now, or when the editor is in a window.
    func focusEditor(then done: @escaping () -> Void = {}) {
        waitingForWindow = window == nil ? done : nil
        if becomeFirstResponder() { done() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, let done = waitingForWindow else { return }
        Task { @MainActor [weak self] in self?.focusEditor(then: done) }
    }

    func resignEditorFocus() { if isFirstResponder { _ = resignFirstResponder() } }

    func configure(palette: EditorPalette, isDark: Bool, options: InlineEditorOptions) {
        guard self.palette != palette || self.isDark != isDark || self.options != options else { return }
        self.palette = palette
        self.isDark = isDark
        self.options = options
        updateInsetsForViewport()
        pasteDelegate = hidesSymbols ? self : nil
        textDragDelegate = hidesSymbols ? self : nil
        tintColor = palette.accent
    }

    private func updateInsetsForViewport() {
        let horizontal = EditorReadingLayout.horizontalInset(
            viewportWidth: bounds.width,
            contentPadding: options.contentPadding,
            maxContentWidth: options.maxReadingWidth
        )
        let target = UIEdgeInsets(
            top: options.contentPadding * 0.75,
            left: horizontal,
            bottom: options.contentPadding * 0.75,
            right: horizontal
        )
        if textContainerInset != target {
            textContainerInset = target
        }
    }

    // MARK: - Hidden Markdown symbols

    private var hidesSymbols: Bool { options.symbols == .never }

    func useFormattedGlyphs() {
        probeStart()
        layoutManager.delegate = formatted.glyphs
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapBlock))
        tap.delegate = blockTaps
        blockTaps.shouldBegin = { [weak self] in self?.checkbox(at: $0) != nil || self?.tableOffset(at: $0) != nil }
        addGestureRecognizer(tap)
    }

    private func checkbox(at point: CGPoint) -> NSRange? {
        guard hidesSymbols, isEditable, markedTextRange == nil else { return nil }
        return formatted.document(for: text).checkboxes.first { box in
            let glyphs = layoutManager.glyphRange(forCharacterRange: box.range, actualCharacterRange: nil)
            return layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
                .offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
                .insetBy(dx: -14, dy: -4)
                .contains(point)
        }?.range
    }

    private func tableOffset(at point: CGPoint) -> Int? {
        guard hidesSymbols, isEditable, markedTextRange == nil else { return nil }
        return (layoutManager as? InlineLayoutManager)?.tableOffset(
            at: CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        )
    }

    @objc private func tapBlock(_ tap: UITapGestureRecognizer) {
        if let offset = tableOffset(at: tap.location(in: self)) {
            _ = becomeFirstResponder()
            selectedRange = NSRange(location: offset, length: 0)
            return
        }
        guard let box = checkbox(at: tap.location(in: self)) else { return }
        let state = NSRange(location: box.location + 1, length: 1)
        let isChecked = (text as NSString).substring(with: state) != " "
        applyMarkdownEdit(MarkdownEdit(range: state, replacement: isChecked ? " " : "x", selection: selectedRange))
    }

    /// Whether UIKit may make this edit itself. When not, the edit that suits the hidden symbols
    /// has been made in its place.
    func allowsPlainEdit(in range: NSRange, replacement: String) -> Bool {
        guard hidesSymbols, !isMakingEdit, !isComposing, markedTextRange == nil,
              undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return true }
        guard let result = FormattedEditing.replace(
            range, with: replacement, in: formatted.document(for: text), selection: selectedRange,
            typingStyles: formatted.typingStyles(at: selectedRange)
        ) else {
            formatted.allow(range, replacement: replacement, in: text)
            return true
        }
        apply(result)
        return false
    }

    /// The text is as the document has it.
    func acceptText() { formatted.accept(text) }

    /// Puts right a change that came some other way than through `allowsPlainEdit`, such as text
    /// composed with an input method. Undo takes back the change and this together.
    func repairUncheckedEdit() -> Bool {
        guard hidesSymbols else {
            acceptText()
            return false
        }
        guard !isMakingEdit, markedTextRange == nil else { return false }
        let isUndo = undoManager?.isUndoing == true || undoManager?.isRedoing == true
        guard !isUndo, let result = formatted.repair(text) else {
            acceptText()
            return false
        }
        apply(result)
        return true
    }

    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        Self.probe("setMarked \(markedText.debugDescription)")
        if markedTextRange == nil { formatted.startComposing(at: self.selectedRange) }
        isComposing = true
        defer { isComposing = false }
        super.setMarkedText(markedText, selectedRange: selectedRange)
    }

    private func apply(_ result: FormattedEditing.Result) {
        if let edit = result.edit {
            // Only moves the cursor, which is nothing to undo.
            if edit.range.length == 0, edit.replacement.isEmpty {
                selectedRange = edit.selection
            } else {
                applyMarkdownEdit(edit)
            }
        }
        formatted.setTypingStyles(result.typingStyles, at: selectedRange.location)
    }

    /// Moves the selection out of the middle of a hidden symbol.
    func restSelection() {
        guard hidesSymbols, !isMakingEdit, !isApplyingStyling, markedTextRange == nil,
              NSMaxRange(selectedRange) <= text.utf16.count else { return }
        let resting = formatted.document(for: text).restingSelection(selectedRange, from: restedOffset)
        restedOffset = resting.location
        if resting != selectedRange { selectedRange = resting }
    }

    /// Text being composed is not styled until it is committed, so it must not take the look of a
    /// hidden symbol beside it.
    func updateTypingAttributes() {
        guard hidesSymbols, markedTextRange == nil, let palette else { return }
        typingAttributes = formatted.typingAttributes(in: textStorage, at: selectedRange.location, base: [
            .font: UIFont.systemFont(ofSize: options.fontSize), .foregroundColor: palette.text,
        ])
    }

    /// UIKit steps through hidden symbols one character at a time, so the plain arrow keys move
    /// by what is on screen instead.
    override var keyCommands: [UIKeyCommand]? {
        guard hidesSymbols, markedTextRange == nil else { return super.keyCommands }
        let arrows = [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow].flatMap { input in
            [UIKeyModifierFlags(), .shift].map { flags in
                let command = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(moveByVisibleCharacter))
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
        }
        return (super.keyCommands ?? []) + arrows
    }

    @objc private func moveByVisibleCharacter(_ command: UIKeyCommand) {
        let document = formatted.document(for: text)
        let forward = command.input == UIKeyCommand.inputRightArrow
        let selection = selectedRange
        if selection.length == 0 { selectionAnchor = selection.location }
        guard command.modifierFlags.contains(.shift) else {
            let offset = if selection.length > 0 {
                document.cursorOffset(forward ? NSMaxRange(selection) : selection.location)
            } else {
                forward ? document.offset(after: selection.location) : document.offset(before: selection.location)
            }
            selectedRange = NSRange(location: offset, length: 0)
            return scrollRangeToVisible(selectedRange)
        }
        // The end that moves is the one away from where the selection started.
        let anchor = selectionAnchor == NSMaxRange(selection) ? NSMaxRange(selection) : selection.location
        let moving = anchor == selection.location ? NSMaxRange(selection) : selection.location
        let moved = forward ? document.offset(after: moving) : document.offset(before: moving)
        selectionAnchor = anchor
        selectedRange = NSRange(location: min(anchor, moved), length: abs(anchor - moved))
    }

    /// Copies Markdown, not text with invisible characters in it.
    override func copy(_ sender: Any?) {
        guard hidesSymbols, selectedRange.length > 0 else { return super.copy(sender) }
        UIPasteboard.general.string = FormattedEditing.markdown(in: selectedRange, of: formatted.document(for: text))
    }

    /// Drags the same Markdown that `copy` takes.
    func textDraggableView(
        _ textDraggableView: UIView & UITextDraggable, itemsForDrag dragRequest: any UITextDragRequest
    ) -> [UIDragItem] {
        dragItems(for: characterRange(dragRequest.dragRange))
    }

    func dragItems(for range: NSRange) -> [UIDragItem] {
        let markdown = FormattedEditing.markdown(in: range, of: formatted.document(for: text))
        return [UIDragItem(itemProvider: NSItemProvider(object: markdown as NSString))]
    }

    override func cut(_ sender: Any?) {
        guard hidesSymbols, isEditable, selectedRange.length > 0 else { return super.cut(sender) }
        copy(sender)
        edit(selectedRange, replacement: "") { super.deleteBackward() }
    }

    /// Pasted and dropped text. UIKit records its own undo for these even when the delegate has
    /// made the edit itself, and undoing both leaves the wrong text behind.
    func textPasteConfigurationSupporting(
        _ textPasteConfigurationSupporting: any UITextPasteConfigurationSupporting,
        performPasteOf attributedString: NSAttributedString,
        to textRange: UITextRange
    ) -> UITextRange {
        let target = characterRange(textRange), pasted = attributedString.string
        edit(target, replacement: pasted) {
            applyMarkdownEdit(MarkdownEdit(
                range: target, replacement: pasted, caret: target.location + pasted.utf16.count
            ))
        }
        return selectedTextRange ?? textRange
    }

    // MARK: Edits that do not ask the delegate
    //
    // UIKit asks `shouldChangeTextIn` about typing, pasting and dropping, but not about edits made
    // by calling the text view. Those go through the same check here, so none can get past it.
    // Asking twice is harmless: an edit that was allowed once is allowed again.

    private func edit(_ range: NSRange, replacement: String, plain: () -> Void) {
        if allowsPlainEdit(in: range, replacement: replacement) { plain() }
    }

    override func insertText(_ text: String) {
        Self.probe("insertText \(text.debugDescription) \(probeState)"); defer { Self.probe("insertText done \(probeState)") }
        edit(selectedRange, replacement: text) { super.insertText(text) }
    }

    override func deleteBackward() {
        Self.probe("deleteBackward \(probeState)")
        var range = selectedRange
        if range.length == 0, range.location > 0 {
            range = (text as NSString).rangeOfComposedCharacterSequence(at: range.location - 1)
        }
        edit(range, replacement: "") { super.deleteBackward() }
    }

    override func replace(_ range: UITextRange, withText text: String) {
        Self.probe("replace \(text.debugDescription) \(probeState)"); defer { Self.probe("replace done \(probeState)") }
        edit(characterRange(range), replacement: text) { super.replace(range, withText: text) }
    }

    private func characterRange(_ range: UITextRange) -> NSRange {
        NSRange(
            location: offset(from: beginningOfDocument, to: range.start), length: offset(from: range.start, to: range.end)
        )
    }

    private func setLink(_ address: String, selection: NSRange, in document: FormattedDocument) {
        if let result = FormattedEditing.setLink(address, in: document, selection: selection) { apply(result) }
    }

    private func editLink() {
        guard let presenter = window?.rootViewController?.topmostPresented else { return }
        let document = formatted.document(for: text)
        let selection = selectedRange
        let address = FormattedEditing.linkAddress(in: document, selection: selection)
        let alert = UIAlertController(
            title: address == nil ? String(localized: "Add Link") : String(localized: "Edit Link"),
            message: nil, preferredStyle: .alert
        )
        alert.addTextField { field in
            field.text = address
            field.placeholder = "https://example.com"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.accessibilityLabel = String(localized: "Link address")
        }
        func finish(_ address: String) {
            guard text.isSameText(as: document.source) else { return }
            setLink(address, selection: selection, in: document)
            focusEditor()
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if address != nil {
            alert.addAction(UIAlertAction(title: String(localized: "Remove Link"), style: .destructive) { _ in finish("") })
        }
        let save = UIAlertAction(
            title: address == nil ? String(localized: "Add") : String(localized: "Save"), style: .default
        ) { [weak alert] _ in finish(alert?.textFields?.first?.text ?? "") }
        alert.addAction(save)
        alert.preferredAction = save
        presenter.present(alert, animated: true)
    }

    func applyFormat(_ action: MarkdownFormatAction) {
        guard isEditable, markedTextRange == nil else { return }
        if hidesSymbols {
            if action == .link { return editLink() }
            if let style = InlineTextStyle(action) {
                if let result = FormattedEditing.toggle(
                    style, in: formatted.document(for: text), selection: selectedRange,
                    typingStyles: formatted.typingStyles(at: selectedRange)
                ) { apply(result) }
                return
            }
            if let result = FormattedEditing.format(
                action, in: formatted.document(for: text), selection: selectedRange
            ) { apply(result) }
            return
        }
        applyMarkdownEdit(MarkdownFormatter.apply(action, to: text, selection: selectedRange))
    }

    override func paste(_ sender: Any?) {
        // The pasteboard is read only when a link could result.
        guard isEditable, markedTextRange == nil, options.autoLinkPastedURLs, selectedRange.length > 0,
              let pasted = UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString,
              let edit = MarkdownFormatter.pasteURL(pasted, into: text, selection: selectedRange) else {
            super.paste(sender)
            return
        }
        if hidesSymbols {
            guard let result = FormattedEditing.setLink(
                pasted, in: formatted.document(for: text), selection: selectedRange
            ) else { return super.paste(sender) }
            return apply(result)
        }
        applyMarkdownEdit(edit)
    }

    private func applyMarkdownEdit(_ edit: MarkdownEdit) {
        let ns = text as NSString
        guard edit.range.location >= 0, NSMaxRange(edit.range) <= ns.length else { return }
        // Edit through UITextInput so UIKit registers undo; writing to the text storage
        // directly leaves the undo stack out of step with the buffer. Styling is held
        // back until the caret is placed, then the delegate is told once.
        isApplyingStyling = true
        isMakingEdit = true
        if let start = position(from: beginningOfDocument, offset: edit.range.location),
           let end = position(from: start, offset: edit.range.length),
           let target = textRange(from: start, to: end) {
            replace(target, withText: edit.replacement)
        } else {
            textStorage.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        selectedRange = edit.selection
        isApplyingStyling = false
        isMakingEdit = false
        acceptText()
        delegate?.textViewDidChange?(self)
    }

    func applyInlineStyling() {
        guard !isApplyingStyling, markedTextRange == nil, let palette else { return }
        let source = text ?? ""
        let selection = selectedRange
        if isFirstResponder == lastStyledFocus && source.isSameText(as: lastStyledSource)
            && palette == lastStyledPalette && options == lastStyledOptions {
            if selection == lastStyledSelection { return }
            // Only the symbols of the active line, or a block that opens around the cursor, depend on
            // where the cursor is. Restyling for nothing also moves the text under iOS's edit menu,
            // which can crash.
            if options.symbols == .always
                || options.symbols == .never && formatted.opensSameBlock(lastStyledSelection, selection, in: source)
                || inlineCaretStaysOnLine(in: source, from: lastStyledSelection, to: selection) {
                lastStyledSelection = selection
                return
            }
        }
        isApplyingStyling = true
        defer { isApplyingStyling = false }

        lastStyledFocus = isFirstResponder
        lastStyledSource = source
        lastStyledSelection = selection
        lastStyledPalette = palette
        lastStyledOptions = options

        let fullRange = NSRange(location: 0, length: textStorage.length)
        guard fullRange.length > 0 else { return }

        let baseSize = options.fontSize
        let baseFont = UIFont.systemFont(ofSize: baseSize, weight: .regular)
        let baseParagraph = NSMutableParagraphStyle()
        baseParagraph.lineSpacing = options.lineSpacing
        let runs = InlineMarkdownStyler.styleRuns(in: source, activeSelection: selection)

        textStorage.beginEditing()
        textStorage.setAttributes([
            .font: baseFont,
            .foregroundColor: palette.text,
            .paragraphStyle: baseParagraph,
        ], range: fullRange)

        for run in runs {
            guard run.range.location >= 0, NSMaxRange(run.range) <= textStorage.length, run.range.length > 0 else {
                continue
            }
            switch run.kind {
            case .heading(let level):
                let size = FormattedInlineEditing.headingSize(level: level, base: baseSize)
                textStorage.addAttribute(.font, value: UIFont.systemFont(ofSize: size, weight: .bold), range: run.range)
            case .bold:
                addFontTrait(.traitBold, range: run.range, fallback: baseFont)
            case .italic:
                addFontTrait(.traitItalic, range: run.range, fallback: baseFont)
            case .strikethrough:
                textStorage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: run.range)
            case .inlineCode:
                textStorage.addAttributes([
                    .font: UIFont.monospacedSystemFont(ofSize: max(11, baseSize - 2), weight: .regular),
                    .backgroundColor: palette.accent.withAlphaComponent(0.10),
                ], range: run.range)
            case .codeFence:
                textStorage.addAttributes([
                    .font: UIFont.monospacedSystemFont(ofSize: max(11, baseSize - 3), weight: .regular),
                    .backgroundColor: palette.text.withAlphaComponent(0.06),
                ], range: run.range)
            case .blockquote:
                let para = NSMutableParagraphStyle()
                para.headIndent = 14
                para.firstLineHeadIndent = 14
                para.lineSpacing = options.lineSpacing
                textStorage.addAttributes([
                    .foregroundColor: palette.text.withAlphaComponent(0.75),
                    .paragraphStyle: para,
                ], range: run.range)
            case .link:
                textStorage.addAttributes([
                    .foregroundColor: palette.accent,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                ], range: run.range)
            case .listMarker:
                textStorage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.55), range: run.range)
            case .taskCheckbox(let checked):
                textStorage.addAttributes([
                    .font: UIFont.monospacedSystemFont(ofSize: max(11, baseSize - 1), weight: .medium),
                    .foregroundColor: palette.text.withAlphaComponent(checked ? 0.85 : 0.55),
                ], range: run.range)
            case .horizontalRule:
                textStorage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.35), range: run.range)
            case .tableHeader:
                textStorage.addAttributes([
                    .font: UIFont.monospacedSystemFont(ofSize: max(11, baseSize - 2), weight: .bold),
                    .backgroundColor: palette.text.withAlphaComponent(0.06),
                ], range: run.range)
            case .tableDelimiter:
                textStorage.addAttributes([
                    .font: UIFont.monospacedSystemFont(ofSize: max(11, baseSize - 2), weight: .regular),
                    .foregroundColor: palette.text.withAlphaComponent(0.45),
                ], range: run.range)
            case .tableRow:
                textStorage.addAttribute(
                    .font,
                    value: UIFont.monospacedSystemFont(ofSize: max(11, baseSize - 2), weight: .regular),
                    range: run.range
                )
            case .tablePipe:
                textStorage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.35), range: run.range)
            case .syntaxMarker(let hidden):
                if hidden && options.symbols == .activeLine {
                    textStorage.addAttributes([
                        .font: UIFont.systemFont(ofSize: 0.01),
                        .foregroundColor: UIColor.clear,
                    ], range: run.range)
                } else {
                    textStorage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.45), range: run.range)
                }
            }
        }
        if options.symbols == .never {
            formatted.style(
                textStorage, source: source, cursor: isFirstResponder ? selection : nil, options: options, palette: palette
            )
        }
        textStorage.endEditing()
        if options.highlightCodeFences {
            scheduleCodeFenceHighlighting(for: source)
        } else {
            highlightTask?.cancel()
        }
    }

    private func scheduleCodeFenceHighlighting(for source: String) {
        highlightTask?.cancel()
        let blocks = InlineMarkdownStyler.codeFenceBlocks(in: source)
        guard !blocks.isEmpty else { return }
        let appearance: CodeFenceHighlighter.Appearance = isDark ? .dark : .light
        let highlighter = self.highlighter
        highlightTask = Task { @MainActor [weak self] in
            let results = await highlightCodeFenceBlocks(blocks, using: highlighter, appearance: appearance)
            guard !Task.isCancelled, !results.isEmpty,
                  let self, self.text == source, self.markedTextRange == nil else { return }
            self.isApplyingStyling = true
            defer { self.isApplyingStyling = false }
            self.textStorage.beginEditing()
            for (bodyRange, styled) in results {
                guard bodyRange.location >= 0, NSMaxRange(bodyRange) <= self.textStorage.length else { continue }
                var utf16Offset = bodyRange.location
                for run in styled.runs {
                    let len = styled[run.range].characters.reduce(0) { $0 + $1.utf16.count }
                    guard len > 0, utf16Offset + len <= NSMaxRange(bodyRange) else {
                        utf16Offset += len
                        continue
                    }
                    if let color = run.foregroundColor {
                        self.textStorage.addAttribute(
                            .foregroundColor,
                            value: UIColor(color),
                            range: NSRange(location: utf16Offset, length: len)
                        )
                    }
                    utf16Offset += len
                }
            }
            self.textStorage.endEditing()
        }
    }

    private func addFontTrait(_ trait: UIFontDescriptor.SymbolicTraits, range: NSRange, fallback: UIFont) {
        textStorage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let current = (value as? UIFont) ?? fallback
            var traits = current.fontDescriptor.symbolicTraits
            traits.insert(trait)
            if let descriptor = current.fontDescriptor.withSymbolicTraits(traits) {
                textStorage.addAttribute(.font, value: UIFont(descriptor: descriptor, size: current.pointSize), range: subrange)
            }
        }
    }
}
#endif

private func highlightCodeFenceBlocks(
    _ blocks: [InlineCodeFenceBlock],
    using highlighter: CodeFenceHighlighter,
    appearance: CodeFenceHighlighter.Appearance
) async -> [(NSRange, AttributedString)] {
    if blocks.count == 1 {
        let block = blocks[0]
        guard !Task.isCancelled,
              let styled = await highlighter.highlight(
                  block.source,
                  fenceTag: block.language,
                  appearance: appearance
              ).styledText else { return [] }
        return [(block.bodyRange, styled)]
    }

    return await withTaskGroup(of: (Int, NSRange, AttributedString?).self) { group in
        for (index, block) in blocks.enumerated() {
            group.addTask {
                guard !Task.isCancelled else { return (index, block.bodyRange, nil) }
                let result = await highlighter.highlight(
                    block.source,
                    fenceTag: block.language,
                    appearance: appearance
                )
                return (index, block.bodyRange, result.styledText)
            }
        }

        var ordered = [(NSRange, AttributedString)?](repeating: nil, count: blocks.count)
        for await (index, range, styled) in group {
            if let styled {
                ordered[index] = (range, styled)
            }
        }
        return ordered.compactMap { $0 }
    }
}
