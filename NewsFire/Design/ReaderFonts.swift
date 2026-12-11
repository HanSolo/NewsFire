//
//  ReaderFonts.swift
//  NewsFire
//

import AppKit
import SwiftUI

/// The fonts offered for article titles and article text.
///
/// A stored value is either one of the built-in keys ("sans", "serif", "rounded", "mono")
/// or the name of any font family installed on this Mac ("Avenir Next", "Iowan Old Style" …).
enum ReaderFonts {
    static let builtIn: [(key: String, label: String)] = [
        ("sans",    "System Sans-serif"),
        ("serif",   "System Serif"),
        ("rounded", "System Rounded"),
        ("mono",    "System Monospaced"),
    ]

    /// All installed font families, sorted. Read once; the list does not change while the app runs.
    static let families: [String] = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") }
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

    static func isBuiltIn(_ key: String) -> Bool {
        builtIn.contains { $0.key == key }
    }

    /// Families for the picker. A family that was chosen earlier but is no longer installed stays
    /// in the list, so the picker never shows an empty selection.
    static func families(including current: String) -> [String] {
        if isBuiltIn(current) || families.contains(current) { return families }
        return [current] + families
    }

    /// CSS `font-family` value for a stored choice.
    static func css(_ key: String) -> String {
        switch key {
            case "sans"    : return "-apple-system, BlinkMacSystemFont, sans-serif"
            case "serif"   : return "ui-serif, 'New York', Georgia, serif"
            case "rounded" : return "ui-rounded, 'SF Pro Rounded', -apple-system, sans-serif"
            case "mono"    : return "ui-monospace, SFMono-Regular, Menlo, monospace"
            default :
                // The name ends up inside a quoted CSS string: keep only harmless characters.
                let safe: String = key.filter { $0 != "\"" && $0 != "'" && $0 != "\\" && $0 != "<" && $0 != ">" && $0 != ";" && $0 != "{" && $0 != "}" && !$0.isNewline }
                return "\"\(safe)\", -apple-system, sans-serif"
        }
    }

    /// SwiftUI font for the preview line in Settings.
    static func swiftUI(_ key: String, size: CGFloat) -> Font {
        switch key {
            case "sans"    : return .system(size: size)
            case "serif"   : return .system(size: size, design: .serif)
            case "rounded" : return .system(size: size, design: .rounded)
            case "mono"    : return .system(size: size, design: .monospaced)
            default        : return .custom(key, size: size)
        }
    }
}

/// Picker with the built-in styles first, followed by every installed font family.
struct ReaderFontPicker: View {
    let title: String
    @Binding var selection: String

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(ReaderFonts.builtIn, id: \.key) { entry in
                Text(entry.label).tag(entry.key)
            }
            Divider()
            ForEach(ReaderFonts.families(including: selection), id: \.self) { family in
                Text(family).tag(family)
            }
        }
    }
}
