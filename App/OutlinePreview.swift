import SwiftUI
import ShaleCore
import Textual
import MermaidRender

struct OutlinePreview: View {
    let markdown: String
    let headings: [OutlineHeading]
    let token: UUID?
    var fontSize: CGFloat = 15
    var previewStyle: PreviewStylePreset = .gitHub
    var contentPadding: CGFloat = 24
    var maxReadingWidth: CGFloat?
    var isEditable = true
    var showsCollapseChevrons = true
    var repairStreamingMarkdown = true
    /// Lays long sections out in pieces. Only Quick Look, which must answer Finder quickly, asks.
    var chunksLongMarkdown = false
    var titleBarStyle: TitleBarStyle = .softBlur
    var collapseAllToken: UUID? = nil
    var expandAllToken: UUID? = nil
    var collapsedSectionIDs: Binding<Set<String>>? = nil
    let toggleTask: (Int) -> Void
    let reveal: (UUID, (String) -> Bool) -> Void

    @State private var localCollapsedSectionIDs: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeCollapsedSectionIDs: Binding<Set<String>> {
        collapsedSectionIDs ?? $localCollapsedSectionIDs
    }

    var body: some View {
        let renderedMarkdown = repairStreamingMarkdown ? MarkdownStreamRepair.repair(markdown) : markdown
        let sections = PreviewSegmenter.sections(markdown: renderedMarkdown, headings: headings)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            if let headingMarkdown = section.headingMarkdown {
                                if showsCollapseChevrons {
                                    let isCollapsed = activeCollapsedSectionIDs.wrappedValue.contains(section.id)
                                    #if os(iOS)
                                    let headingAlignment: VerticalAlignment = .center
                                    #else
                                    let headingAlignment: VerticalAlignment = .firstTextBaseline
                                    #endif
                                    HStack(alignment: headingAlignment, spacing: 6) {
                                        Button {
                                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                                                if isCollapsed {
                                                    activeCollapsedSectionIDs.wrappedValue.remove(section.id)
                                                } else {
                                                    activeCollapsedSectionIDs.wrappedValue.insert(section.id)
                                                }
                                            }
                                        } label: {
                                            Label(
                                                isCollapsed ? "Expand section" : "Collapse section",
                                                systemImage: isCollapsed ? "chevron.right" : "chevron.down"
                                            )
                                            .labelStyle(.iconOnly)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                            #if os(iOS)
                                            .frame(minWidth: 44, minHeight: 44)
                                            #else
                                            .frame(width: 14, height: 14)
                                            #endif
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .help(isCollapsed ? "Expand section" : "Collapse section")
                                        // Names the section, so the buttons differ in VoiceOver's rotor.
                                        .accessibilityLabel(toggleLabel(for: section, isCollapsed: isCollapsed))
                                        .accessibilityIdentifier("shale.sectionToggle.\(section.heading?.slug ?? section.id)")

                                        styledMarkdown(headingMarkdown)
                                    }
                                } else {
                                    styledMarkdown(headingMarkdown)
                                }
                            }
                            if !showsCollapseChevrons || !activeCollapsedSectionIDs.wrappedValue.contains(section.id) {
                                ForEach(Array(section.segments.enumerated()), id: \.offset) { _, segment in
                                    segmentView(segment)
                                }
                            }
                        }
                        .id(section.anchorID)
                    }
                }
                .padding(contentPadding)
                .frame(maxWidth: maxReadingWidth ?? .infinity, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .environment(\.openURL, OpenURLAction { url in
                    openLink(url, proxy: proxy)
                })
            }
            .task(id: token) {
                guard let token else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                reveal(token) { headingID in
                    guard headings.contains(where: { $0.id == headingID }) else { return false }
                    activeCollapsedSectionIDs.wrappedValue.remove(headingID)
                    proxy.scrollTo(headingID, anchor: .top)
                    return true
                }
            }
            .onChange(of: collapseAllToken) {
                guard collapseAllToken != nil else { return }
                activeCollapsedSectionIDs.wrappedValue = Set(sections.compactMap { $0.headingMarkdown != nil ? $0.id : nil })
            }
            .onChange(of: expandAllToken) {
                guard expandAllToken != nil else { return }
                activeCollapsedSectionIDs.wrappedValue.removeAll()
            }
            .scrollContentBackground(.hidden)
            .scrollBounceBehavior(.always)
            .nativeTopScrollEdgeStyle(titleBarStyle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Scrolls to the heading a link such as `[Install](#install)` names. Other links open as usual.
    private func openLink(_ url: URL, proxy: ScrollViewProxy) -> OpenURLAction.Result {
        guard AnchorLinkResolver.isSameDocumentAnchor(url) else { return .systemAction }
        guard let heading = AnchorLinkResolver.heading(for: url, in: headings) else { return .discarded }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            _ = activeCollapsedSectionIDs.wrappedValue.remove(heading.id)
            proxy.scrollTo(heading.id, anchor: .top)
        }
        return .handled
    }

    private func toggleLabel(for section: PreviewSection, isCollapsed: Bool) -> String {
        let title = section.heading?.title ?? "section"
        return isCollapsed ? "Expand \(title)" : "Collapse \(title)"
    }

    @ViewBuilder
    private func segmentView(_ segment: PreviewSegment) -> some View {
        switch segment {
        case .markdown(let text):
            styledMarkdown(text)
        case .taskList(let rows):
            VStack(alignment: .leading, spacing: taskRowSpacing) {
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: taskRowSpacing) {
                        Button {
                            toggleTask(row.index)
                        } label: {
                            Image(systemName: row.isChecked ? "checkmark.square.fill" : "square")
                                .font(.system(size: fontSize))
                                .foregroundStyle(row.isChecked ? Color.accentColor : Color.secondary)
                                #if os(iOS)
                                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                                #endif
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!isEditable)
                        .accessibilityIdentifier("shale.taskCheckbox.\(row.index)")
                        .accessibilityLabel(row.isChecked ? "Completed task" : "Incomplete task")
                        .accessibilityValue(row.text)

                        InlineText(markdown: row.text, syntaxExtensions: [.math])
                            .font(.system(size: fontSize))
                            .strikethrough(row.isChecked)
                            .foregroundStyle(row.isChecked ? .secondary : .primary)
                            .textual.textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(row.indentLevel) * 18)
                }
            }
            .padding(.vertical, 2)
        case .alert(let alert):
            alertCard(alert)
        case .mermaid(let body, _):
            MermaidView(body)
                .padding(12)
                .frame(maxWidth: .infinity)
                .shaleGlassSurface(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.separator.opacity(0.35), lineWidth: 1)
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("shale.mermaidDiagram")
        }
    }

    /// The 44 pt iOS checkbox target already includes the gaps around the task text.
    private var taskRowSpacing: CGFloat {
        #if os(iOS)
        0
        #else
        8
        #endif
    }

    private func alertCard(_ alert: GitHubAlert) -> some View {
        let tint = alertTint(for: alert.kind)
        let cardShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(tint)
                .frame(width: 3.5)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: alert.kind.systemImageName)
                    Text(alert.kind.displayTitle)
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(tint)
                if !alert.body.isEmpty {
                    InlineText(markdown: alert.body, syntaxExtensions: [.math])
                        .font(.system(size: fontSize))
                        .textual.textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shaleGlassSurface(in: cardShape, tint: tint.opacity(0.18))
        .overlay(
            cardShape
                .strokeBorder(tint.opacity(0.25), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shale.alert.\(alert.kind.rawValue)")
    }

    private func alertTint(for kind: AlertKind) -> Color {
        switch kind {
        case .note: .blue
        case .tip: .green
        case .important: .purple
        case .warning: .orange
        case .caution: .red
        }
    }

    @ViewBuilder
    private func styledMarkdown(_ source: String) -> some View {
        let chunks = chunksLongMarkdown ? MarkdownChunker.chunks(for: source) : [source]
        if chunks.count == 1 {
            styledMarkdownChunk(chunks[0])
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(chunks.enumerated()), id: \.offset) { _, chunk in
                    styledMarkdownChunk(chunk)
                }
            }
        }
    }

    @ViewBuilder
    private func styledMarkdownChunk(_ source: String) -> some View {
        if previewStyle == .gitHub {
            StructuredText(markdown: source, syntaxExtensions: [.math])
                .textual.codeBlockStyle(ShaleGitHubCodeBlockStyle())
                .textual.structuredTextStyle(.gitHub)
                .textual.textSelection(.enabled)
                .font(.system(size: fontSize))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            StructuredText(markdown: source, syntaxExtensions: [.math])
                .textual.codeBlockStyle(ShaleGitHubCodeBlockStyle())
                .textual.structuredTextStyle(.default)
                .textual.textSelection(.enabled)
                .font(.system(size: fontSize))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private extension View {
    @ViewBuilder
    func nativeTopScrollEdgeStyle(_ style: TitleBarStyle) -> some View {
        #if os(macOS)
        if #available(macOS 26.0, *) {
            switch style {
            case .softBlur:
                self.scrollEdgeEffectStyle(.soft, for: .top)
            case .frosted, .solid:
                self.scrollEdgeEffectStyle(.hard, for: .top)
            case .transparent:
                self.scrollEdgeEffectStyle(.automatic, for: .top)
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}
