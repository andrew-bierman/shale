import SwiftUI
import ShaleCore
#if os(macOS)
import AppKit
#endif

extension View {
    func floatingWindowBehavior(
        isFloating: Bool,
        isTransparent: Bool,
        hideTitleBar: Bool,
        titleBarStyle: TitleBarStyle,
        isCleanRelativeToDisk: Bool,
        snapTopRightRequest: UUID?
    ) -> some View {
        #if os(macOS)
        background(
            FloatingWindowAccessor(
                isFloating: isFloating,
                isTransparent: isTransparent,
                hideTitleBar: hideTitleBar,
                titleBarStyle: titleBarStyle,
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        configure(view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        configure(view)
    }

    private func configure(_ view: NSVisualEffectView) {
        let shouldOpaque = reduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        view.blendingMode = .behindWindow
        if shouldOpaque {
            view.state = .inactive
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        } else {
            view.state = .active
            view.layer?.backgroundColor = nil
            let desired = nsMaterial(for: style)
            if view.material != desired {
                view.material = desired
            }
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
    let titleBarStyle: TitleBarStyle
    let isCleanRelativeToDisk: Bool
    let snapTopRightRequest: UUID?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { @MainActor in
            apply(to: view.window, coordinator: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let coordinator = context.coordinator
        if let window = nsView.window,
           coordinator.lastWindowID == ObjectIdentifier(window),
           coordinator.lastApplied == desiredState,
           snapTopRightRequest == coordinator.handledSnap,
           (!isCleanRelativeToDisk || (window.windowController?.document as? NSDocument)?.isDocumentEdited != true) {
            return
        }
        Task { @MainActor in
            apply(to: nsView.window, coordinator: coordinator)
        }
    }

    private var effectiveTransparent: Bool {
        isTransparent
            && !reduceTransparency
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private var desiredState: Coordinator.AppliedState {
        Coordinator.AppliedState(
            isFloating: isFloating,
            isTransparent: effectiveTransparent,
            hideTitleBar: hideTitleBar,
            titleBarStyle: titleBarStyle
        )
    }

    @MainActor
    private func apply(to window: NSWindow?, coordinator: Coordinator) {
        guard let window else { return }
        let windowID = ObjectIdentifier(window)
        if coordinator.lastWindowID != windowID {
            coordinator.lastWindowID = windowID
            coordinator.lastApplied = nil
            coordinator.initialFullSizeContentView = window.styleMask.contains(.fullSizeContentView)
        }

        let desired = desiredState

        if coordinator.lastApplied != desired {
            coordinator.lastApplied = desired

            if isFloating {
                window.level = .floating
                window.collectionBehavior.insert(.canJoinAllSpaces)
            } else {
                window.level = .normal
                window.collectionBehavior.remove(.canJoinAllSpaces)
            }

            if desired.isTransparent {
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
                window.titlebarAppearsTransparent = (titleBarStyle == .transparent)
                window.toolbarStyle = .unified
                if coordinator.initialFullSizeContentView == false {
                    window.styleMask.remove(.fullSizeContentView)
                } else {
                    window.styleMask.insert(.fullSizeContentView)
                }
                window.isMovableByWindowBackground = false
                window.standardWindowButton(.closeButton)?.isHidden = false
                window.standardWindowButton(.miniaturizeButton)?.isHidden = false
                window.standardWindowButton(.zoomButton)?.isHidden = false
            }

            window.invalidateShadow()
        }

        if isCleanRelativeToDisk,
           let doc = window.windowController?.document as? NSDocument,
           doc.isDocumentEdited {
            DispatchQueue.main.async { [weak window] in
                if let doc = window?.windowController?.document as? NSDocument, doc.isDocumentEdited {
                    doc.updateChangeCount(.changeCleared)
                }
            }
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
                let shouldAnimate = !reduceMotion
                    && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                window.setFrame(
                    NSRect(origin: origin, size: NSSize(width: targetWidth, height: targetHeight)),
                    display: true,
                    animate: shouldAnimate
                )
            }
        }
    }

    final class Coordinator {
        struct AppliedState: Equatable {
            let isFloating: Bool
            let isTransparent: Bool
            let hideTitleBar: Bool
            let titleBarStyle: TitleBarStyle
        }

        var lastWindowID: ObjectIdentifier?
        var initialFullSizeContentView: Bool?
        var lastApplied: AppliedState?
        var handledSnap: UUID?
    }
}
#endif
