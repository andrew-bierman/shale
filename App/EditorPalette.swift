import SwiftUI
#if os(macOS)
import AppKit
typealias EditorColor = NSColor
#else
import UIKit
typealias EditorColor = UIColor
#endif

enum ShaleTheme: String, CaseIterable, Identifiable {
    case system = "System"
    case catppuccin = "Catppuccin"
    case tokyoNight = "Tokyo Night"
    case rosePine = "Rosé Pine"
    case gruvbox = "Gruvbox"
    case dracula = "Dracula"
    case kanagawa = "Kanagawa"
    case github = "GitHub"
    case nord = "Nord"
    case solarized = "Solarized"
    case oneDark = "One Dark"

    var id: Self { self }

    var usesNativeBackground: Bool { self == .system }

    var accessibilityLabel: String {
        self == .system ? "System theme, follows system appearance" : "\(rawValue) theme"
    }

    var accessibilityIdentifier: String {
        "shale.theme.\(rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))"
    }

    static func resolve(_ rawValue: String) -> Self {
        Self(rawValue: rawValue) ?? .system
    }

    func palette(dark: Bool, highContrast: Bool) -> EditorPalette {
        let colors: (UInt32, UInt32, UInt32)
        switch (self, dark) {
        case (.system, _):
            #if os(macOS)
            return .init(
                background: .windowBackgroundColor,
                text: .labelColor,
                accent: .controlAccentColor,
                selection: .selectedTextBackgroundColor,
                selectionText: .selectedTextColor,
                focus: .controlAccentColor
            )
            #else
            return .init(
                background: .systemBackground,
                text: .label,
                accent: .tintColor,
                selection: .systemBlue,
                selectionText: .white,
                focus: .systemBlue
            )
            #endif
        case (.catppuccin, false): colors = (0xEFF1F5, 0x4C4F69, 0x1E66F5) // Latte
        case (.catppuccin, true):  colors = (0x1E1E2E, 0xCDD6F4, 0x89B4FA) // Mocha
        case (.tokyoNight, false): colors = (0xD5D6DB, 0x343B58, 0x2959AA) // Day
        case (.tokyoNight, true):  colors = (0x1A1B26, 0xC0CAF5, 0x7AA2F7) // Night
        case (.rosePine, false):   colors = (0xFAF4ED, 0x575279, 0x286983) // Dawn
        case (.rosePine, true):    colors = (0x191724, 0xE0DEF4, 0x9CCFD8) // Main
        case (.gruvbox, false):    colors = (0xFBF1C7, 0x3C3836, 0x076678) // Light
        case (.gruvbox, true):     colors = (0x282828, 0xEBDBB2, 0x83A598) // Dark
        case (.dracula, false):    colors = (0xFFFBEB, 0x1F1F1F, 0x644AC9) // Alucard
        case (.dracula, true):     colors = (0x282A36, 0xF8F8F2, 0xBD93F9) // Dracula
        case (.kanagawa, false):   colors = (0xF2ECBC, 0x545464, 0x4D699B) // Lotus
        case (.kanagawa, true):    colors = (0x1F1F28, 0xDCD7BA, 0x7E9CD8) // Wave
        case (.github, false):     colors = (0xFFFFFF, 0x1F2328, 0x0969DA) // Light
        case (.github, true):      colors = (0x0D1117, 0xE6EDF3, 0x58A6FF) // Dark
        case (.nord, false):       colors = (0xECEFF4, 0x2E3440, 0x345879)
        case (.nord, true):        colors = (0x2E3440, 0xECEFF4, 0x88C0D0)
        case (.solarized, false):  colors = (0xFDF6E3, 0x364C55, 0x075F89)
        case (.solarized, true):   colors = (0x002B36, 0xE5DDC8, 0x79C8F2)
        case (.oneDark, false):    colors = (0xFAFAFA, 0x282C34, 0x254F93)
        case (.oneDark, true):     colors = (0x282C34, 0xE6E9EF, 0x91BCF0)
        }

        let text = highContrast ? EditorPalette.color(dark ? 0xFFFFFF : 0x000000) : EditorPalette.color(colors.1)
        let accent = EditorPalette.color(colors.2)
        return .init(
            background: EditorPalette.color(colors.0),
            text: text,
            accent: accent,
            selection: accent,
            selectionText: EditorPalette.color(dark ? 0x101317 : 0xFFFFFF),
            focus: highContrast ? text : accent
        )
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
        EditorColor(
            red: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255,
            alpha: 1
        )
    }

    var surface: Color { Color(background) }
    var foreground: Color { Color(text) }
    var link: Color { Color(accent) }
    var glassTint: Color { Color(accent).opacity(0.14) }
}
