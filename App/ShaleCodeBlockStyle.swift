import SwiftUI
import Textual

struct ShaleGitHubCodeBlockStyle: StructuredText.CodeBlockStyle {
    @State private var copied = false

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
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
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
                .accessibilityIdentifier("shale.codeBlock.copyButton")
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
        .background(.quaternary.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.separator.opacity(0.45), lineWidth: 1)
        )
        .textual.blockSpacing(.init(top: 0, bottom: 16))
    }
}
