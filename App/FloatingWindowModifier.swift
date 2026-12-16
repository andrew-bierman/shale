import SwiftUI
#if os(macOS)
import AppKit
#endif

extension View {
    func floatingWindowBehavior(isFloating: Bool, snapTopRightRequest: UUID?) -> some View {
        #if os(macOS)
        background(
            FloatingWindowAccessor(isFloating: isFloating, snapTopRightRequest: snapTopRightRequest)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        )
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct FloatingWindowAccessor: NSViewRepresentable {
    let isFloating: Bool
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
                window.setFrame(NSRect(origin: origin, size: NSSize(width: targetWidth, height: targetHeight)), display: true, animate: true)
            }
        }
    }

    final class Coordinator {
        var handledSnap: UUID?
    }
}
#endif
