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
                                        .shaleGlassSurface(
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                case .displayMath(let body, _):
                                    StructuredText(markdown: "$$\(body)$$", syntaxExtensions: [.math])
                                        .textual.structuredTextStyle(.gitHub)
                                        .textual.textSelection(.enabled)
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .shaleGlassSurface(
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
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
            guard Self.mayContainRichBlocks(source) else {
                if !richBlocks.isEmpty {
                    richBlocks = []
                }
                return
            }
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
            if richBlocks != parsed {
                richBlocks = parsed
            }
        }
    }

    /// Single-pass UTF-8 prefilter avoiding full `Document(parsing:)` AST builds when neither
    /// `$$` display math nor a `mermaid` fence token can exist in `markdown`.
    private static func mayContainRichBlocks(_ markdown: String) -> Bool {
        let utf8 = markdown.utf8
        guard !utf8.isEmpty else { return false }
        let mermaidLower: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (
            UInt8(ascii: "m"), UInt8(ascii: "e"), UInt8(ascii: "r"),
            UInt8(ascii: "m"), UInt8(ascii: "a"), UInt8(ascii: "i"), UInt8(ascii: "d")
        )
        var prevDollar = false
        var idx = utf8.startIndex
        while idx < utf8.endIndex {
            let byte = utf8[idx]
            if byte == UInt8(ascii: "$") {
                if prevDollar { return true }
                prevDollar = true
            } else {
                prevDollar = false
                if (byte | 0x20) == mermaidLower.0 {
                    var cursor = utf8.index(after: idx)
                    if cursor < utf8.endIndex, (utf8[cursor] | 0x20) == mermaidLower.1 {
                        cursor = utf8.index(after: cursor)
                        if cursor < utf8.endIndex, (utf8[cursor] | 0x20) == mermaidLower.2 {
                            cursor = utf8.index(after: cursor)
                            if cursor < utf8.endIndex, (utf8[cursor] | 0x20) == mermaidLower.3 {
                                cursor = utf8.index(after: cursor)
                                if cursor < utf8.endIndex, (utf8[cursor] | 0x20) == mermaidLower.4 {
                                    cursor = utf8.index(after: cursor)
                                    if cursor < utf8.endIndex, (utf8[cursor] | 0x20) == mermaidLower.5 {
                                        cursor = utf8.index(after: cursor)
                                        if cursor < utf8.endIndex, (utf8[cursor] | 0x20) == mermaidLower.6 {
                                            return true
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            idx = utf8.index(after: idx)
        }
        return false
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
