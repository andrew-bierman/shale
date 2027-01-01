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
    var hideInactiveSyntaxMarkers = true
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
        editor.string = text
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
            if !editor.hasMarkedText(), !editor.string.utf16.elementsEqual(text.wrappedValue.utf16) {
                text.wrappedValue = editor.string
            }
            editor.applyInlineStyling()
        }

        /// A composition committed without a text change (e.g. by clicking elsewhere)
        /// sends no `textDidChange`, so push the committed text to the binding here.
        func compositionEnded(in editor: InlineMacTextView) {
            guard !isSyncing, !editor.hasMarkedText() else { return }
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
        applyMarkdownEdit(edit)
    }

    override func mouseDown(with event: NSEvent) {
        if isEditable, event.clickCount == 1,
           let layout = layoutManager, let container = textContainer {
            let point = convert(event.locationInWindow, from: nil)
            let containerPoint = NSPoint(
                x: point.x - textContainerOrigin.x,
                y: point.y - textContainerOrigin.y
            )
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
        super.mouseDown(with: event)
    }

    func applyFormat(_ action: MarkdownFormatAction) {
        guard isEditable, !hasMarkedText() else { return }
        let edit = MarkdownFormatter.apply(action, to: string, selection: selectedRange())
        applyMarkdownEdit(edit)
    }

    private func applyMarkdownEdit(_ edit: MarkdownEdit) {
        let ns = string as NSString
        guard edit.range.location >= 0, NSMaxRange(edit.range) <= ns.length else { return }
        if shouldChangeText(in: edit.range, replacementString: edit.replacement) {
            textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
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
        guard !isApplyingStyling, !hasMarkedText(), let storage = textStorage, let palette else { return }
        let source = string
        let selection = selectedRange()
        if !force && source == lastStyledSource && palette == lastStyledPalette && options == lastStyledOptions {
            if selection == lastStyledSelection { return }
            if inlineCaretStaysOnLine(in: source, from: lastStyledSelection, to: selection) {
                lastStyledSelection = selection
                return
            }
        }
        isApplyingStyling = true
        defer { isApplyingStyling = false }

        if source != lastStyledSource {
            // Folds are kept by line number, so an edit above one has to carry it along.
            foldedStartLines = EditorFolding.remapStartLines(foldedStartLines, from: lastStyledSource, to: source)
        }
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
                let size: CGFloat = switch level {
                case 1: baseSize + 9
                case 2: baseSize + 5
                case 3: baseSize + 2
                default: baseSize
                }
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
                if hidden && options.hideInactiveSyntaxMarkers {
                    storage.addAttributes([
                        .font: NSFont.systemFont(ofSize: 0.01),
                        .foregroundColor: NSColor.clear,
                    ], range: run.range)
                } else {
                    storage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.45), range: run.range)
                }
            }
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
        let editor = InlineMobileTextView(textKit1Frame: .zero)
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
        editor.text = text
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
            guard !isSyncing, let editor = textView as? InlineMobileTextView else { return }
            if editor.markedTextRange == nil, !editor.text.utf16.elementsEqual(text.wrappedValue.utf16) {
                text.wrappedValue = editor.text
            }
            editor.applyInlineStyling()
        }

        /// A composition committed without a text change (e.g. by tapping elsewhere)
        /// sends no `textViewDidChange`, so push the committed text to the binding here.
        func compositionEnded(in editor: InlineMobileTextView) {
            guard !isSyncing, editor.markedTextRange == nil else { return }
            if !editor.text.utf16.elementsEqual(text.wrappedValue.utf16) {
                text.wrappedValue = editor.text
            }
            Task { @MainActor [weak editor] in
                editor?.applyInlineStyling()
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isSyncing, let editor = textView as? InlineMobileTextView else { return }
            editor.applyInlineStyling()
        }
    }
}

final class InlineMobileTextView: UITextView {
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

    func resignEditorFocus() { if isFirstResponder { resignFirstResponder() } }

    func configure(palette: EditorPalette, isDark: Bool, options: InlineEditorOptions) {
        guard self.palette != palette || self.isDark != isDark || self.options != options else { return }
        self.palette = palette
        self.isDark = isDark
        self.options = options
        updateInsetsForViewport()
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

    func applyFormat(_ action: MarkdownFormatAction) {
        guard isEditable, markedTextRange == nil else { return }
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
        applyMarkdownEdit(edit)
    }

    private func applyMarkdownEdit(_ edit: MarkdownEdit) {
        let ns = text as NSString
        guard edit.range.location >= 0, NSMaxRange(edit.range) <= ns.length else { return }
        // Edit through UITextInput so UIKit registers undo; writing to the text storage
        // directly leaves the undo stack out of step with the buffer. Styling is held
        // back until the caret is placed, then the delegate is told once.
        isApplyingStyling = true
        if let start = position(from: beginningOfDocument, offset: edit.range.location),
           let end = position(from: start, offset: edit.range.length),
           let target = textRange(from: start, to: end) {
            replace(target, withText: edit.replacement)
        } else {
            textStorage.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        selectedRange = edit.selection
        isApplyingStyling = false
        delegate?.textViewDidChange?(self)
    }

    func applyInlineStyling() {
        guard !isApplyingStyling, markedTextRange == nil, let palette else { return }
        let source = text ?? ""
        let selection = selectedRange
        if source == lastStyledSource && palette == lastStyledPalette && options == lastStyledOptions {
            if selection == lastStyledSelection { return }
            if inlineCaretStaysOnLine(in: source, from: lastStyledSelection, to: selection) {
                lastStyledSelection = selection
                return
            }
        }
        isApplyingStyling = true
        defer { isApplyingStyling = false }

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
                let size: CGFloat = switch level {
                case 1: baseSize + 9
                case 2: baseSize + 5
                case 3: baseSize + 2
                default: baseSize
                }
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
                if hidden && options.hideInactiveSyntaxMarkers {
                    textStorage.addAttributes([
                        .font: UIFont.systemFont(ofSize: 0.01),
                        .foregroundColor: UIColor.clear,
                    ], range: run.range)
                } else {
                    textStorage.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.45), range: run.range)
                }
            }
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
