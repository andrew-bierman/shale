import SwiftUI
import ShaleCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

private extension NSLayoutManager {
    func paragraphBounds(_ characters: NSRange, in container: NSTextContainer) -> CGRect {
        if characters.length == 0 {
            return extraLineFragmentRect
        }
        let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        return boundingRect(forGlyphRange: glyphs, in: container)
    }
}

#if os(macOS)
final class EditorScrollView: NSScrollView {
    var viewportChanged: (() -> Void)?
    private var previousSize: CGSize = .zero

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let notifications = NotificationCenter.default
        notifications.removeObserver(self, name: NSScrollView.didLiveScrollNotification, object: self)
        if window != nil {
            notifications.addObserver(self, selector: #selector(didLiveScroll(_:)),
                                      name: NSScrollView.didLiveScrollNotification, object: self)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        (documentView as? MacMarkdownTextView)?.noteManualScroll()
        super.scrollWheel(with: event)
    }

    @objc private func didLiveScroll(_ notification: Notification) {
        (documentView as? MacMarkdownTextView)?.noteManualScroll()
    }

    override func layout() {
        super.layout()
        let size = contentView.bounds.size
        guard size != previousSize else { return }
        previousSize = size
        viewportChanged?()
    }
}

final class MacMarkdownTextView: NSTextView {
    private var mode: ShaleWritingMode = .normal
    private var palette: EditorPalette?
    private var appliedPalette: EditorPalette?
    private var highContrast = false
    private var presentationScheduled = false
    private var manuallyScrolled = false

    func configure(mode: ShaleWritingMode, palette: EditorPalette, highContrast: Bool) {
        guard self.mode != mode || self.palette != palette || self.highContrast != highContrast else { return }
        if self.mode != mode { manuallyScrolled = false }
        self.mode = mode
        self.palette = palette
        self.highContrast = highContrast
        schedulePresentation()
    }

    override func paste(_ sender: Any?) {
        pasteAsPlainText(sender)
    }

    func noteManualScroll() {
        manuallyScrolled = true
    }

    func schedulePresentation(caretMoved: Bool = false) {
        if caretMoved { manuallyScrolled = false }
        guard !presentationScheduled else { return }
        presentationScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            presentationScheduled = false
            applyPalette()
            needsDisplay = true
            if mode == .typewriter && isEditable && !manuallyScrolled { centerCaret() }
        }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard mode == .focus, let palette, let layout = layoutManager, let container = textContainer else { return }
        palette.focus.setFill()
        for selection in selectedRanges {
            for paragraph in EditorGeometry.paragraphs(in: string, selection: selection.rangeValue) {
                let bounds = layout.paragraphBounds(paragraph, in: container)
                let height = max(bounds.height, layout.defaultLineHeight(for: font ?? .systemFont(ofSize: 13)))
                let marker = NSRect(x: 5, y: bounds.minY + textContainerOrigin.y,
                                    width: highContrast ? 4 : 2, height: height)
                if marker.intersects(dirtyRect) { marker.fill() }
            }
        }
    }

    private func applyPalette() {
        guard let palette, appliedPalette != palette, !hasMarkedText() else { return }
        appliedPalette = palette
        backgroundColor = palette.background
        enclosingScrollView?.backgroundColor = palette.background
        textColor = palette.text
        insertionPointColor = palette.accent
        selectedTextAttributes = [.backgroundColor: palette.selection, .foregroundColor: palette.selectionText]
    }

    private func centerCaret() {
        guard let layout = layoutManager, let container = textContainer, let scroll = enclosingScrollView else { return }
        layout.ensureLayout(for: container)
        let cursor = NSMaxRange(selectedRange())
        let line: CGRect
        if cursor == string.utf16.count && !layout.extraLineFragmentRect.isEmpty {
            line = layout.extraLineFragmentRect
        } else if layout.numberOfGlyphs > 0 {
            let character = min(max(0, string.utf16.count - 1), cursor)
            let glyph = layout.glyphIndexForCharacter(at: character)
            line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        } else {
            return
        }
        let clip = scroll.contentView
        let offset = EditorGeometry.centeredOffset(
            lineMidpoint: line.midY + textContainerOrigin.y, viewportHeight: clip.bounds.height,
            topInset: 0, bottomInset: 0, contentHeight: bounds.height
        )
        guard abs(clip.bounds.minY - offset) > 0.5 else { return }
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: offset))
        scroll.reflectScrolledClipView(clip)
    }
}
#else
extension UITextView {
    /// Creates a TextKit 1 text view through the designated initializer.
    ///
    /// `init(usingTextLayoutManager:)` is an Objective-C factory that leaves a Swift subclass's stored
    /// properties uninitialized, which crashed the inline editor when a document opened straight into it.
    convenience init(textKit1Frame frame: CGRect, layout: NSLayoutManager = NSLayoutManager()) {
        let storage = NSTextStorage()
        let container = NSTextContainer(size: CGSize(width: frame.width, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        self.init(frame: frame, textContainer: container)
        // Only the storage owns the layout manager until the text view has adopted the container.
        withExtendedLifetime(storage) {}
    }
}

final class MobileMarkdownTextView: UITextView {
    var viewportChanged: (() -> Void)?
    private var mode: ShaleWritingMode = .normal
    private var palette: EditorPalette?
    private var appliedPalette: EditorPalette?
    private var highContrast = false
    private var previousSize: CGSize = .zero
    private var previousInsets: UIEdgeInsets = .zero
    private var presentationScheduled = false
    private var manuallyScrolled = false
    private let focusMarker = CAShapeLayer()

    func configure(mode: ShaleWritingMode, palette: EditorPalette, highContrast: Bool) {
        guard self.mode != mode || self.palette != palette || self.highContrast != highContrast else { return }
        if self.mode != mode { manuallyScrolled = false }
        self.mode = mode
        self.palette = palette
        self.highContrast = highContrast
        schedulePresentation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard previousSize != bounds.size || previousInsets != adjustedContentInset else { return }
        previousSize = bounds.size
        previousInsets = adjustedContentInset
        viewportChanged?()
        schedulePresentation()
    }

    func noteManualScroll() {
        manuallyScrolled = true
    }

    func schedulePresentation(caretMoved: Bool = false) {
        if caretMoved { manuallyScrolled = false }
        guard !presentationScheduled else { return }
        presentationScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            presentationScheduled = false
            applyPalette()
            updateFocusMarker()
            if mode == .typewriter && isEditable && !manuallyScrolled { centerCaret() }
        }
    }

    private func updateFocusMarker() {
        guard mode == .focus, let palette else {
            focusMarker.isHidden = true
            return
        }
        if focusMarker.superlayer == nil { layer.addSublayer(focusMarker) }

        let path = CGMutablePath()
        for paragraph in EditorGeometry.paragraphs(in: text, selection: selectedRange) {
            let bounds = layoutManager.paragraphBounds(paragraph, in: textContainer)
            path.addRect(CGRect(x: 5, y: bounds.minY + textContainerInset.top,
                                width: highContrast ? 4 : 2, height: max(bounds.height, font?.lineHeight ?? 17)))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focusMarker.frame = CGRect(origin: .zero, size: contentSize)
        focusMarker.path = path
        focusMarker.fillColor = palette.focus.resolvedColor(with: traitCollection).cgColor
        focusMarker.isHidden = false
        CATransaction.commit()
    }

    private func applyPalette() {
        guard let palette, appliedPalette != palette, markedTextRange == nil else { return }
        appliedPalette = palette
        backgroundColor = palette.background
        textColor = palette.text
        tintColor = palette.selection
    }

    private func centerCaret() {
        guard !isDragging, !isDecelerating, let position = selectedTextRange?.end else { return }
        let insets = adjustedContentInset
        let line = caretRect(for: position)
        guard !line.isNull, !line.isInfinite else { return }
        let offset = EditorGeometry.centeredOffset(
            lineMidpoint: line.midY, viewportHeight: bounds.height,
            topInset: insets.top, bottomInset: insets.bottom, contentHeight: contentSize.height
        )
        guard abs(contentOffset.y - offset) > 0.5 else { return }
        setContentOffset(CGPoint(x: contentOffset.x, y: offset), animated: false)
    }
}
#endif
