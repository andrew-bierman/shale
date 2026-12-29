import SwiftUI
import ShaleCore
import Textual
import MermaidRender

struct InlineRichDrawer: View {
    let markdown: String
    @Binding var isExpanded: Bool
    var availableHeight: CGFloat? = nil
    @State private var richBlocks: [PreviewBlock] = []

    private var drawerMaxHeight: CGFloat {
        guard let availableHeight else { return 240 }
        return min(240, max(0, floor(availableHeight * 0.35)))
    }

    var body: some View {
        Group {
            if !richBlocks.isEmpty {
                Divider()
                DisclosureGroup(isExpanded: $isExpanded) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(richBlocks.enumerated()), id: \.offset) { _, block in
                                switch block {
                                case .mermaid(let body, _):
                                    MermaidView(body)
                                        .padding(10)
                                        .frame(maxWidth: .infinity)
                                        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                                case .displayMath(let body, _):
                                    StructuredText(markdown: "$$\(body)$$", syntaxExtensions: [.math])
                                        .textual.structuredTextStyle(.gitHub)
                                        .textual.textSelection(.enabled)
                                default:
                                    EmptyView()
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .scrollContentBackground(.hidden)
                    .frame(maxHeight: drawerMaxHeight)
                } label: {
                    Text("Diagrams & Math (\(richBlocks.count))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .shaleGlassSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
        }
        .task(id: markdown) {
            let source = markdown
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let parsed = await Task.detached(priority: .userInitiated) {
                PreviewParser.parse(source).filter {
                    switch $0 {
                    case .mermaid, .displayMath: true
                    default: false
                    }
                }
            }.value
            guard !Task.isCancelled else { return }
            richBlocks = parsed
        }
    }
}

#if os(iOS)
extension View {
    /// Disables the vertical bar on iOS 27.1+ for sheets with a lone action or horizontal search field.
    @ViewBuilder
    func disablingVerticalToolbar() -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            toolbarVerticalBehavior(.disabled)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Hides the visual title while keeping the navigation title for back-button identity.
    @ViewBuilder
    func hidingNavigationTitle(_ hide: Bool) -> some View {
        if hide {
            toolbar(removing: .title)
        } else {
            self
        }
    }
}
#endif

#if os(macOS)
extension View {
    @ViewBuilder
    func windowContainerTransparency(_ isTransparent: Bool) -> some View {
        if #available(macOS 15.0, *), isTransparent {
            self.containerBackground(.clear, for: .window)
        } else {
            self
        }
    }

    @ViewBuilder
    func shaleTitleBarStyle(
        _ style: TitleBarStyle,
        isChromeHidden: Bool,
        solidBackground: Color?
    ) -> some View {
        if isChromeHidden {
            self.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            switch style {
            case .softBlur:
                self.toolbarBackgroundVisibility(.automatic, for: .windowToolbar)
            case .frosted:
                #if compiler(>=6.2)
                if #available(macOS 26.0, *) {
                    self.toolbarBackgroundVisibility(.automatic, for: .windowToolbar)
                } else {
                    self
                        .toolbarBackground(.regularMaterial, for: .windowToolbar)
                        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
                }
                #else
                self
                    .toolbarBackground(.regularMaterial, for: .windowToolbar)
                    .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
                #endif
            case .solid:
                self
                    .toolbarBackground(
                        solidBackground ?? Color(nsColor: .windowBackgroundColor),
                        for: .windowToolbar
                    )
                    .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
            case .transparent:
                self.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            }
        }
    }
}
#endif
