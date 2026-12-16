import SwiftUI
import ShaleCore
import WebKit

struct RichPreview<Fallback: View>: View {
    let blocks: [PreviewBlock]
    let fallback: () -> Fallback

    @Environment(\.colorScheme) private var colorScheme
    @State private var height: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            PreviewWebView(blocks: blocks, dark: colorScheme == .dark, height: $height)
                .frame(height: max(1, height))
                .opacity(height > 0 ? 1 : 0)
                .accessibilityHidden(height == 0)
            if height == 0 {
                fallback()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if os(macOS)
private final class PassthroughScrollWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}
#endif

@MainActor
private struct PreviewWebView {
    let blocks: [PreviewBlock]
    let dark: Bool
    @Binding var height: CGFloat
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeWebView(coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(coordinator, name: "previewHeight")
        #if os(macOS)
        let view = PassthroughScrollWebView(frame: .zero, configuration: configuration)
        #else
        let view = WKWebView(frame: .zero, configuration: configuration)
        #endif
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
        view.allowsBackForwardNavigationGestures = false
        view.allowsLinkPreview = false
        #if os(macOS)
        view.underPageBackgroundColor = .clear
        view.setValue(false, forKey: "drawsBackground")
        #else
        view.isOpaque = false
        view.backgroundColor = .clear
        // Allow the preview's own horizontal overflow regions to receive touches.
        // Vertical scrolling belongs to the surrounding native preview pane.
        view.scrollView.alwaysBounceVertical = false
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        #endif
        coordinator.loadShell(in: view)
        return view
    }

    func updateWebView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.onHeight = { height = $0 }
        coordinator.onOpen = { openURL($0) }
        coordinator.submit(blocks, dark: dark, in: view)
    }

    static func dismantleWebView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.invalidate()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "previewHeight")
        view.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private struct Request: Equatable {
            let blocks: [PreviewBlock]
            let dark: Bool
        }

        private var request: Request?
        private var generation = 0
        private var shell: URL?
        private var shellNavigation: WKNavigation?
        private var loadingTask: Task<Void, Never>?
        private var renderTask: Task<Void, Never>?
        private var attemptedShellRecovery = false
        private var loaded = false
        private var presented = false
        private var invalidated = false
        var onHeight: (CGFloat) -> Void = { _ in }
        var onOpen: (URL) -> Void = { _ in }

        func loadShell(in view: WKWebView) {
            guard let shell = Bundle.main.url(forResource: "preview", withExtension: "html", subdirectory: "PreviewAssets") else {
                return
            }
            self.shell = shell
            loadingTask = Task { [weak self, weak view] in
                // Fail closed if the independent network rule could not be installed.
                let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
                guard let ruleList = try? await WKContentRuleListStore.default()?.compileContentRuleList(
                    forIdentifier: "shale-preview-no-network-v1", encodedContentRuleList: rules
                ), !Task.isCancelled, let self, !invalidated, let view else { return }
                view.configuration.userContentController.add(ruleList)
                navigateToShell(shell, in: view)
            }
        }

        private func navigateToShell(_ shell: URL, in view: WKWebView) {
            shellNavigation = view.loadFileURL(shell, allowingReadAccessTo: shell.deletingLastPathComponent())
        }

        func submit(_ blocks: [PreviewBlock], dark: Bool, in view: WKWebView) {
            let next = Request(blocks: blocks, dark: dark)
            guard next != request else { return }
            request = next
            generation += 1
            render(in: view)
        }

        private func render(in view: WKWebView) {
            guard loaded, !invalidated, renderTask == nil else { return }
            renderTask = Task { [weak self, weak view] in
                guard let self, let view else { return }
                defer {
                    if !Task.isCancelled { renderTask = nil }
                }
                while !Task.isCancelled, loaded, let request {
                    let revision = generation
                    do {
                        let result = try await view.callAsyncJavaScript(
                            """
                            await globalThis.renderShalePreview(blocks, dark);
                            return Math.ceil(document.getElementById('preview').getBoundingClientRect().height);
                            """,
                            arguments: ["blocks": request.blocks.map(\.webValue), "dark": request.dark],
                            in: nil, contentWorld: .page
                        )
                        guard loaded, !Task.isCancelled, !invalidated else { return }
                        if revision != generation { continue }
                        presented = true
                        reportHeight(result)
                    } catch {
                        guard !Task.isCancelled, !invalidated else { return }
                        if revision != generation { continue }
                        fail()
                    }
                    return
                }
            }
        }

        private func reportHeight(_ value: Any?) {
            guard let number = value as? NSNumber,
                  number.doubleValue.isFinite, number.doubleValue >= 0 else { return }
            onHeight(max(1, CGFloat(number.doubleValue)))
        }

        func invalidate() {
            invalidated = true
            loadingTask?.cancel()
            renderTask?.cancel()
            renderTask = nil
            onHeight = { _ in }
            onOpen = { _ in }
        }

        private func fail() {
            loaded = false
            presented = false
            onHeight(0)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !invalidated, let navigation, navigation === shellNavigation else { return }
            loaded = true
            render(in: webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            guard !invalidated, let navigation, navigation === shellNavigation else { return }
            shellNavigation = nil
            fail()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            self.webView(webView, didFail: navigation, withError: error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard !invalidated else { return }
            renderTask?.cancel()
            renderTask = nil
            fail()
            // A shell navigation exists only after the offline content rule was installed.
            guard !attemptedShellRecovery, shellNavigation != nil, let shell else { return }
            attemptedShellRecovery = true
            navigateToShell(shell, in: webView)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard presented, renderTask == nil, message.frameInfo.isMainFrame else { return }
            reportHeight(message.body)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard !invalidated, let url = action.request.url else { return .cancel }
            if !loaded, action.navigationType == .other, action.targetFrame?.isMainFrame == true, url == shell {
                return .allow
            }
            if action.navigationType == .linkActivated, action.sourceFrame.isMainFrame,
               let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                onOpen(url)
            }
            return .cancel
        }

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? { nil }
    }
}

#if os(macOS)
extension PreviewWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) { updateWebView(view, coordinator: context.coordinator) }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        dismantleWebView(view, coordinator: coordinator)
    }
}
#else
extension PreviewWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) { updateWebView(view, coordinator: context.coordinator) }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        dismantleWebView(view, coordinator: coordinator)
    }
}
#endif

extension PreviewBlock {
    var containsRichContent: Bool {
        switch self {
        case .mermaid, .displayMath: true
        case .heading(_, let content), .paragraph(let content): content.contains(where: \.containsMath)
        case .list(_, let items): items.contains { $0.blocks.contains(where: \.containsRichContent) }
        case .quote(let children), .alert(_, let children): children.contains(where: \.containsRichContent)
        case .table(let table): ([table.header] + table.rows).contains { row in
            row.contains { cell in cell.contains(where: \.containsMath) }
        }
        default: false
        }
    }

    fileprivate var webValue: [String: Any] {
        switch self {
        case .heading(let level, let content): ["kind": "heading", "level": level, "children": content.map(\.webValue)]
        case .paragraph(let content): ["kind": "paragraph", "children": content.map(\.webValue)]
        case .list(let start, let items):
            ["kind": "list", "start": start.map { NSNumber(value: $0) as Any } ?? NSNull(), "items": items.map { item in
                ["children": item.blocks.map(\.webValue), "checked": item.task.map { NSNumber(value: $0.isChecked) as Any } ?? NSNull()]
            }]
        case .quote(let children): ["kind": "quote", "children": children.map(\.webValue)]
        case .alert(let kind, let children):
            ["kind": "alert", "title": kind.displayTitle, "children": children.map(\.webValue)]
        case .table(let table):
            ["kind": "table",
             "header": table.header.map { $0.map(\.webValue) },
             "rows": table.rows.map { $0.map { $0.map(\.webValue) } },
             "alignments": table.alignments.map { $0.map { String(describing: $0) } ?? "" }]
        case .code(let body, _): ["kind": "code", "body": body]
        case .literalHTML(let body): ["kind": "html", "body": body]
        case .thematicBreak: ["kind": "rule"]
        case .mermaid(let body, let source): ["kind": "mermaid", "body": body, "source": source]
        case .displayMath(let body, let source): ["kind": "display-math", "body": body, "source": source]
        }
    }
}

private extension PreviewInline {
    var containsMath: Bool {
        switch self {
        case .math: true
        case .emphasis(let children), .strong(let children), .strikethrough(let children),
             .link(_, let children), .image(_, let children): children.contains(where: \.containsMath)
        default: false
        }
    }

    var webValue: [String: Any] {
        switch self {
        case .text(let body): ["kind": "text", "body": body]
        case .emphasis(let content): ["kind": "em", "children": content.map(\.webValue)]
        case .strong(let content): ["kind": "strong", "children": content.map(\.webValue)]
        case .strikethrough(let content): ["kind": "s", "children": content.map(\.webValue)]
        case .link(let destination, let label): ["kind": "link", "destination": destination ?? "", "children": label.map(\.webValue)]
        case .image(_, let alt): ["kind": "image", "children": alt.map(\.webValue)]
        case .code(let body): ["kind": "code", "body": body]
        case .softBreak: ["kind": "space"]
        case .hardBreak: ["kind": "br"]
        case .math(let body, let source): ["kind": "math", "body": body, "source": source]
        }
    }
}
