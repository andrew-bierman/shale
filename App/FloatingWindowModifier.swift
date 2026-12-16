import SwiftUI
#if os(macOS)
import AppKit
#endif

extension View {
    func floatingWindowBehavior(
        isFloating: Bool,
        isTransparent: Bool,
        hideTitleBar: Bool,
        isCleanRelativeToDisk: Bool,
        snapTopRightRequest: UUID?
    ) -> some View {
        #if os(macOS)
        background(
            FloatingWindowAccessor(
                isFloating: isFloating,
                isTransparent: isTransparent,
                hideTitleBar: hideTitleBar,
                isCleanRelativeToDisk: isCleanRelativeToDisk,
                snapTopRightRequest: snapTopRightRequest
            )
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        )
        #else
        self
        #endif
    }
}

#if os(macOS)
struct VisualEffectBackdrop: NSViewRepresentable {
    let style: WindowVibrancyStyle

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = nsMaterial(for: style)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.blendingMode = .behindWindow
        view.state = .active
        let desired = nsMaterial(for: style)
        if view.material != desired {
            view.material = desired
        }
    }

    private func nsMaterial(for style: WindowVibrancyStyle) -> NSVisualEffectView.Material {
        switch style {
        case .hud: .hudWindow
        case .sidebar: .sidebar
        case .popover: .popover
        }
    }
}

private struct FloatingWindowAccessor: NSViewRepresentable {
    let isFloating: Bool
    let isTransparent: Bool
    let hideTitleBar: Bool
    let isCleanRelativeToDisk: Bool
    let snapTopRightRequest: UUID?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { @MainActor in
            apply(to: view.window, coordinator: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        Task { @MainActor in
            apply(to: nsView.window, coordinator: context.coordinator)
        }
    }

    @MainActor
    private func apply(to window: NSWindow?, coordinator: Coordinator) {
        guard let window else { return }
        if isFloating {
            window.level = .floating
            window.collectionBehavior.insert(.canJoinAllSpaces)
        } else {
            window.level = .normal
            window.collectionBehavior.remove(.canJoinAllSpaces)
        }

        if isTransparent {
            window.isOpaque = false
            window.backgroundColor = .clear
        } else {
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
        }

        if hideTitleBar {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
            window.standardWindowButton(.closeButton)?.isHidden = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
        } else {
            window.titleVisibility = .visible
            window.titlebarAppearsTransparent = isTransparent
            window.isMovableByWindowBackground = false
            window.standardWindowButton(.closeButton)?.isHidden = false
            window.standardWindowButton(.miniaturizeButton)?.isHidden = false
            window.standardWindowButton(.zoomButton)?.isHidden = false
        }

        if isCleanRelativeToDisk {
            DispatchQueue.main.async { [weak window] in
                if let doc = window?.windowController?.document as? NSDocument, doc.isDocumentEdited {
                    doc.updateChangeCount(.changeCleared)
                }
            }
        }

        window.invalidateShadow()
        window.contentView?.needsDisplay = true
        if !hideTitleBar {
            window.display()
        }

        if let snapTopRightRequest, coordinator.handledSnap != snapTopRightRequest {
            coordinator.handledSnap = snapTopRightRequest
            if let screen = window.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                let currentSize = window.frame.size
                let targetWidth = min(max(currentSize.width, 460), visible.width * 0.55)
                let targetHeight = min(max(currentSize.height, 560), visible.height * 0.85)
                let origin = NSPoint(
                    x: visible.maxX - targetWidth - 16,
                    y: visible.maxY - targetHeight - 16
                )
                window.setFrame(
                    NSRect(origin: origin, size: NSSize(width: targetWidth, height: targetHeight)),
                    display: true,
                    animate: true
                )
            }
        }
    }

    final class Coordinator {
        var handledSnap: UUID?
    }
}
#endif
