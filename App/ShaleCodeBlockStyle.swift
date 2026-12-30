import SwiftUI
import ShaleCore
import Textual

struct ShaleGitHubCodeBlockStyle: StructuredText.CodeBlockStyle {
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let language = configuration.languageHint?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !language.isEmpty {
                    Text(language)
                        .font(.caption.monospaced().weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("shale.codeBlock.language")
                }
                Spacer()
                Button {
                    configuration.codeBlock.copyToPasteboard()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                        copied = true
                    }
                    resetTask?.cancel()
                    resetTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        guard !Task.isCancelled else { return }
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                            copied = false
                        }
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(copied ? Color.accentColor : Color.secondary)
                        #if os(iOS)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.success, trigger: copied) { _, isCopied in isCopied }
                .accessibilityIdentifier("shale.codeBlock.copyButton")
                .accessibilityValue(copied ? "Copied to clipboard" : "")
                .help("Copy code block")
            }
            .padding(.horizontal, 12)
            #if !os(iOS)
            .padding(.vertical, 7)
            #endif

            Divider()
                .opacity(0.35)

            Overflow {
                configuration.label
                    .textual.lineSpacing(.fontScaled(0.225))
                    .textual.fontScale(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .monospaced()
                    .padding(14)
            }
        }
        .shaleGlassSurface(in: cardShape)
        .overlay(
            cardShape
                .strokeBorder(.separator.opacity(0.45), lineWidth: 1)
        )
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
        }
        .textual.blockSpacing(.init(top: 0, bottom: 16))
    }
}
