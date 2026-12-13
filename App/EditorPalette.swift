import SwiftUI
#if os(macOS)
import AppKit
typealias EditorColor = NSColor
#else
import UIKit
typealias EditorColor = UIColor
#endif

enum VellumTheme: String, CaseIterable, Identifiable {
    case system = "Default"
    case nord = "Nord"
    case solarized = "Solarized"
    case oneDark = "One Dark"

    var id: Self { self }

    func palette(dark: Bool, highContrast: Bool) -> EditorPalette {
        let colors: (UInt32, UInt32, UInt32)
        switch (self, dark) {
        case (.system, _):
            #if os(macOS)
            return .init(background: .textBackgroundColor, text: .textColor, accent: .linkColor,
                         selection: .selectedTextBackgroundColor, selectionText: .selectedTextColor,
                         focus: .controlAccentColor)
            #else
            return .init(background: .systemBackground, text: .label, accent: .link,
                         selection: .systemBlue, selectionText: .white, focus: .systemBlue)
            #endif
        case (.nord, false): colors = (0xECEFF4, 0x2E3440, 0x345879)
        case (.nord, true): colors = (0x2E3440, 0xECEFF4, 0x88C0D0)
        case (.solarized, false): colors = (0xFDF6E3, 0x364C55, 0x075F89)
        case (.solarized, true): colors = (0x002B36, 0xE5DDC8, 0x79C8F2)
        case (.oneDark, false): colors = (0xFAFAFA, 0x282C34, 0x254F93)
        case (.oneDark, true): colors = (0x282C34, 0xE6E9EF, 0x91BCF0)
        }

        let text = highContrast ? EditorPalette.color(dark ? 0xFFFFFF : 0x000000) : EditorPalette.color(colors.1)
        let accent = EditorPalette.color(colors.2)
        return .init(background: EditorPalette.color(colors.0), text: text, accent: accent,
                     selection: accent, selectionText: EditorPalette.color(dark ? 0x101317 : 0xFFFFFF),
                     focus: highContrast ? text : accent)
    }
}

struct EditorPalette: Equatable {
    let background: EditorColor
    let text: EditorColor
    let accent: EditorColor
    let selection: EditorColor
    let selectionText: EditorColor
    let focus: EditorColor

    static func color(_ rgb: UInt32) -> EditorColor {
        EditorColor(red: CGFloat((rgb >> 16) & 255) / 255,
                    green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    var surface: Color { Color(background) }
    var foreground: Color { Color(text) }
    var link: Color { Color(accent) }
}
