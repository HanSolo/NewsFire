//
//  ReaderStyle.swift
//  NewsFire
//
//  How the reading pane looks: colour theme, text weight, spacing and width.
//  Only the article itself follows these settings; the rest of the window follows macOS.
//

import AppKit
import NaturalLanguage
import SwiftUI
import WebKit

// MARK: - Theme

/// Colours of the reading pane, independent of the macOS appearance.
enum ReaderTheme: String, CaseIterable, Identifiable {
    case system
    case paper
    case sepia
    case slate
    case night

    var id: String { rawValue }

    var label: String {
        switch self {
            case .system : return "System"
            case .paper  : return "Paper"
            case .sepia  : return "Sepia"
            case .slate  : return "Slate"
            case .night  : return "Night"
        }
    }

    var isCustom: Bool { self != .system }

    var isDark: Bool { self == .slate || self == .night }

    /// Background, text and link colour as 0xRRGGBB.
    private var palette: (background: UInt32, text: UInt32, link: UInt32) {
        switch self {
            case .system : return (0xFFFFFF, 0x000000, 0x0A84FF)     // not used: the system colours apply
            case .paper  : return (0xFFFFFF, 0x111111, 0x0B57D0)     // white paper, black ink
            case .sepia  : return (0xF4ECD8, 0x433422, 0x8A4B14)     // old paper, dark brown ink
            case .slate  : return (0x2B2D31, 0xD8D8D8, 0x8AB4F8)
            case .night  : return (0x000000, 0xEDEDED, 0x6CB2FF)     // black, soft white
        }
    }

    var backgroundCSS : String { Self.css(palette.background) }
    var textCSS       : String { Self.css(palette.text) }
    var linkCSS       : String { Self.css(palette.link) }

    var nsBackground: NSColor? { isCustom ? Self.nsColor(palette.background) : nil }
    var backgroundColor: Color? {
        guard let ns = nsBackground else { return nil }
        return Color(nsColor: ns)
    }
    var textColor: Color? { isCustom ? Color(nsColor: Self.nsColor(palette.text)) : nil }

    private static func css(_ value: UInt32) -> String {
        String(format: "#%06X", value)
    }

    private static func nsColor(_ value: UInt32) -> NSColor {
        let red   : CGFloat = CGFloat((value >> 16) & 0xFF) / 255
        let green : CGFloat = CGFloat((value >> 8) & 0xFF) / 255
        let blue  : CGFloat = CGFloat(value & 0xFF) / 255
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}

// MARK: - Settings and CSS

enum ReaderStyle {
    static let themeKey            : String = "readerTheme"
    static let weightKey           : String = "readerWeight"
    static let lineHeightKey       : String = "readerLineHeight"
    static let widthKey            : String = "readerWidth"
    static let paragraphSpacingKey : String = "readerParagraphSpacing"
    static let hyphenateKey        : String = "readerHyphenate"
    static let justifyKey          : String = "readerJustify"
    static let fontKey             : String = "readerFont"
    static let titleFontKey        : String = "readerTitleFont"
    static let sizeKey             : String = "readerFontSize"

    static let defaultWeight           : Int    = 400
    static let defaultLineHeight       : Double = 1.6
    static let defaultWidth            : Double = 700
    static let defaultParagraphSpacing : Double = 1.0
    static let defaultSize             : Double = 17

    static let sizeRange : ClosedRange<Double> = 14...24

    static let weights: [(value: Int, label: String)] = [
        (200, "Thin"), (300, "Light"), (400, "Regular"), (500, "Medium"), (700, "Bold"),
    ]

    static func fontWeight(_ value: Int) -> Font.Weight {
        switch value {
            case ..<250 : return .thin
            case ..<350 : return .light
            case ..<450 : return .regular
            case ..<600 : return .medium
            default     : return .bold
        }
    }

    /// Bold inside the text has to stay visibly bolder than the text itself.
    static func strongWeight(for weight: Int) -> Int {
        max(600, min(weight + 300, 800))
    }

    /// Rules that come after the basic style sheet and override it.
    static func extraCSS(theme: ReaderTheme, weight: Int, paragraphSpacing: Double, hyphenate: Bool, justify: Bool) -> String {
        var css: String = """
        p { margin-top: 0; margin-bottom: \(paragraphSpacing)em; }
        b, strong { font-weight: \(strongWeight(for: weight)); }
        """

        if hyphenate {
            css += "\nhtml, body { -webkit-hyphens: auto; hyphens: auto; }"
        }
        if justify {
            css += "\n.nf-page p, .nf-page li { text-align: justify; }"
        }

        if theme.isCustom {
            // Feeds bring their own colours. In a fixed theme the theme wins, so text stays readable.
            css += """

            :root { color-scheme: \(theme.isDark ? "dark" : "light"); }
            html, body { background: \(theme.backgroundCSS) !important; color: \(theme.textCSS) !important; }
            .nf-page * { color: inherit !important; background-color: transparent !important; }
            .nf-page a, .nf-page a *, .nf-page .nf-source { color: \(theme.linkCSS) !important; }
            .nf-page pre { background: rgba(127, 127, 127, 0.16) !important; }
            """
        }
        return css
    }

    /// The language of the article text, so that hyphenation follows the right rules.
    static func language(of html: String) -> String {
        let sample: String = HTMLText.plain(html, limit: 600)
        let recognizer: NLLanguageRecognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        return recognizer.dominantLanguage?.rawValue ?? "en"
    }

    /// Bigger or smaller text from the menu or the keyboard. 0 resets to the default size.
    static func stepSize(by delta: Double) {
        let defaults: UserDefaults = UserDefaults.standard
        let current: Double = (defaults.object(forKey: sizeKey) as? Double) ?? defaultSize
        let next: Double = delta == 0 ? defaultSize : min(max(current + delta, sizeRange.lowerBound), sizeRange.upperBound)
        defaults.set(next, forKey: sizeKey)
    }

    static func resetAll() {
        let defaults: UserDefaults = UserDefaults.standard
        defaults.set(ReaderTheme.system.rawValue, forKey: themeKey)
        defaults.set(defaultWeight, forKey: weightKey)
        defaults.set(defaultLineHeight, forKey: lineHeightKey)
        defaults.set(defaultWidth, forKey: widthKey)
        defaults.set(defaultParagraphSpacing, forKey: paragraphSpacingKey)
        defaults.set(false, forKey: hyphenateKey)
        defaults.set(false, forKey: justifyKey)
        defaults.set(defaultSize, forKey: sizeKey)
        defaults.set("serif", forKey: fontKey)
        defaults.set("sans", forKey: titleFontKey)
    }
}

// MARK: - Menu commands

struct ReaderCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            Button("Bigger Text") { ReaderStyle.stepSize(by: 1) }
                .keyboardShortcut("+", modifiers: .command)
            Button("Smaller Text") { ReaderStyle.stepSize(by: -1) }
                .keyboardShortcut("-", modifiers: .command)
            Button("Default Text Size") { ReaderStyle.stepSize(by: 0) }
                .keyboardShortcut("0", modifiers: .command)
        }
    }
}

// MARK: - Scrolling the article from the keyboard

/// Remembers the reading pane, so the article list can scroll it with the space bar.
final class ReaderScroller {
    static let shared: ReaderScroller = ReaderScroller()

    weak var webView: WKWebView?

    /// Scrolls one page. At the end of the article, going forward calls `atEnd` instead.
    func scroll(forward: Bool, atEnd: @escaping () -> Void) {
        guard let webView else {
            if forward { atEnd() }
            return
        }
        guard forward else {
            webView.scrollPageUp(nil)
            return
        }
        let script: String = "(window.innerHeight + window.scrollY) >= (document.body.scrollHeight - 4)"
        webView.evaluateJavaScript(script) { (value: Any?, error: Error?) in
            let atBottom: Bool = (value as? Bool) ?? false
            if atBottom {
                atEnd()
            } else {
                webView.scrollPageDown(nil)
            }
        }
    }
}

// MARK: - Controls

/// All reading settings in one place: used in Settings and in the "Aa" popover of the article.
struct ReaderStyleControls: View {
    var showsPreview: Bool = false

    @AppStorage(ReaderStyle.themeKey)            private var themeRaw         : String = ReaderTheme.system.rawValue
    @AppStorage(ReaderStyle.fontKey)             private var readerFont       : String = "serif"
    @AppStorage(ReaderStyle.titleFontKey)        private var readerTitleFont  : String = "sans"
    @AppStorage(ReaderStyle.sizeKey)             private var size             : Double = ReaderStyle.defaultSize
    @AppStorage(ReaderStyle.weightKey)           private var weight           : Int    = ReaderStyle.defaultWeight
    @AppStorage(ReaderStyle.lineHeightKey)       private var lineHeight       : Double = ReaderStyle.defaultLineHeight
    @AppStorage(ReaderStyle.widthKey)            private var width            : Double = ReaderStyle.defaultWidth
    @AppStorage(ReaderStyle.paragraphSpacingKey) private var paragraphSpacing : Double = ReaderStyle.defaultParagraphSpacing
    @AppStorage(ReaderStyle.hyphenateKey)        private var hyphenate        : Bool   = false
    @AppStorage(ReaderStyle.justifyKey)          private var justify          : Bool   = false

    var body: some View {
        Group {
            Group {
                LabeledContent("Theme") {
                    HStack(spacing: 8) {
                        ForEach(ReaderTheme.allCases) { theme in
                            swatch(theme)
                        }
                    }
                }

                ReaderFontPicker(title: "Title font", selection: $readerTitleFont)
                ReaderFontPicker(title: "Text font",  selection: $readerFont)

                Picker("Weight", selection: $weight) {
                    ForEach(ReaderStyle.weights, id: \.value) { entry in
                        Text(entry.label).tag(entry.value)
                    }
                }
            }

            Group {
                sliderRow("Text size", value: $size, range: ReaderStyle.sizeRange, step: 1, text: "\(Int(size)) pt")
                sliderRow("Line spacing", value: $lineHeight, range: 1.3...2.0, step: 0.05, text: String(format: "%.2f", lineHeight))
                sliderRow("Text width", value: $width, range: 480...960, step: 20, text: "\(Int(width)) px")
                sliderRow("Paragraph spacing", value: $paragraphSpacing, range: 0.4...2.0, step: 0.1, text: String(format: "%.1f", paragraphSpacing))
            }

            Group {
                Toggle("Hyphenation", isOn: $hyphenate)
                Toggle("Justified text", isOn: $justify)

                if showsPreview {
                    ReaderPreview()
                }

                HStack {
                    Text("Not every font has every weight.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset") { ReaderStyle.resetAll() }
                }
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, text: String) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: step)
                    .frame(width: 140)
                Text(text)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }

    private func swatch(_ theme: ReaderTheme) -> some View {
        let selected: Bool = themeRaw == theme.rawValue
        return Button {
            themeRaw = theme.rawValue
        } label: {
            ZStack {
                Circle()
                    .fill(theme.backgroundColor ?? Color(nsColor: .textBackgroundColor))
                Text("Aa")
                    .font(.system(size: 12, weight: .semibold, design: .serif))
                    .foregroundStyle(theme.textColor ?? Color.primary)
            }
            .frame(width: 30, height: 30)
            .overlay(Circle().strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: selected ? 3 : 1))
        }
        .buttonStyle(.plain)
        .help(theme.label)
        .accessibilityLabel(theme.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A short sample in the chosen theme, font, weight and spacing.
struct ReaderPreview: View {
    @AppStorage(ReaderStyle.themeKey)      private var themeRaw        : String = ReaderTheme.system.rawValue
    @AppStorage(ReaderStyle.fontKey)       private var readerFont      : String = "serif"
    @AppStorage(ReaderStyle.titleFontKey)  private var readerTitleFont : String = "sans"
    @AppStorage(ReaderStyle.sizeKey)       private var size            : Double = ReaderStyle.defaultSize
    @AppStorage(ReaderStyle.weightKey)     private var weight          : Int    = ReaderStyle.defaultWeight
    @AppStorage(ReaderStyle.lineHeightKey) private var lineHeight      : Double = ReaderStyle.defaultLineHeight

    var body: some View {
        let theme: ReaderTheme = ReaderTheme(rawValue: themeRaw) ?? .system
        VStack(alignment: .leading, spacing: 6) {
            Text("The quick brown fox")
                .font(ReaderFonts.swiftUI(readerTitleFont, size: 22).weight(.bold))
            Text("jumps over the lazy dog, then reads the news.")
                .font(ReaderFonts.swiftUI(readerFont, size: size).weight(ReaderStyle.fontWeight(weight)))
                .lineSpacing(max(lineHeight - 1.2, 0) * size * 0.6)
        }
        .foregroundStyle(theme.textColor ?? Color.primary)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.backgroundColor ?? Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}
