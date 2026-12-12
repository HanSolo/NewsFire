//
//  HTMLContentView.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftUI
import WebKit


/// Renders feed HTML content (including <img> tags) in a WKWebView.
struct HTMLContentView: NSViewRepresentable {
    let html: String
    /// Used as the base URL so relative image/link URLs resolve.
    var baseURL: URL? = nil

    @AppStorage(ReaderStyle.fontKey)             private var readerFont       : String = "serif"
    @AppStorage(ReaderStyle.sizeKey)             private var readerFontSize   : Double = ReaderStyle.defaultSize
    /// Font of the article headline and of sub-headings inside the article.
    @AppStorage(ReaderStyle.titleFontKey)        private var readerTitleFont  : String = "sans"
    @AppStorage(ReaderStyle.themeKey)            private var themeRaw         : String = ReaderTheme.system.rawValue
    @AppStorage(ReaderStyle.weightKey)           private var weight           : Int    = ReaderStyle.defaultWeight
    @AppStorage(ReaderStyle.lineHeightKey)       private var lineHeight       : Double = ReaderStyle.defaultLineHeight
    @AppStorage(ReaderStyle.widthKey)            private var textWidth        : Double = ReaderStyle.defaultWidth
    @AppStorage(ReaderStyle.paragraphSpacingKey) private var paragraphSpacing : Double = ReaderStyle.defaultParagraphSpacing
    @AppStorage(ReaderStyle.hyphenateKey)        private var hyphenate        : Bool   = false
    @AppStorage(ReaderStyle.justifyKey)          private var justify          : Bool   = false

    private var theme: ReaderTheme { ReaderTheme(rawValue: themeRaw) ?? .system }

    func makeNSView(context: Context) -> WKWebView {
        let configuration: WKWebViewConfiguration = WKWebViewConfiguration()
        // Feed content is untrusted: never run scripts from it.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView: WKWebView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        ReaderScroller.shared.webView = webView

        // Neutral background that follows the system appearance.
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        // Only reload when the content actually changed — otherwise
        // every SwiftUI redraw would reload the page and flicker images.
        if #available(macOS 12.0, *) {
            nsView.underPageBackgroundColor = theme.nsBackground ?? NSColor.clear
        }
        let page: String = wrap(html: html)
        guard context.coordinator.lastHTML != page else { return }
        context.coordinator.lastHTML = page
        nsView.loadHTMLString(page, baseURL: baseURL)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    // MARK: - HTML wrapper

    private func wrap(html: String) -> String {
        let bodyFont: String = ReaderFonts.css(readerFont)
        let titleFont: String = ReaderFonts.css(readerTitleFont)
        let size: Double = min(max(readerFontSize, 13), 26)
        let lineHeightValue: Double = min(max(lineHeight, 1.2), 2.2)
        let widthValue: Int = Int(min(max(textWidth, 400), 1200))
        let language: String = hyphenate ? ReaderStyle.language(of: html) : "en"
        let extra: String = ReaderStyle.extraCSS(theme: theme, weight: weight, paragraphSpacing: paragraphSpacing, hyphenate: hyphenate, justify: justify)

        return """
        <!DOCTYPE html>
        <html lang="\(language)">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http: data:; media-src https: http:; style-src 'unsafe-inline'; frame-src https://www.youtube.com https://www.youtube-nocookie.com https://player.vimeo.com">
        <style>
          :root { color-scheme: light dark; }
          html, body {
            margin: 0;
            padding: 0;
            background: transparent;
            font-family: \(bodyFont);
            font-size: \(size)px;
            line-height: \(lineHeightValue);
            font-weight: \(weight);
            word-wrap: break-word;
            overflow-wrap: break-word;
          }
          .nf-page {
            max-width: \(widthValue)px;
            margin: 0 auto;
            padding: 36px 28px 120px;
          }
          .nf-head { margin-bottom: 28px; }
          .nf-source {
            font: 600 12px -apple-system, sans-serif;
            letter-spacing: 0.08em;
            text-transform: uppercase;
            color: #0a84ff;
            color: -apple-system-control-accent;
            margin-bottom: 10px;
          }
          .nf-head h1 {
            font-weight: 700;
            font-size: 32px;
            line-height: 1.15;
            font-family: \(titleFont);
            letter-spacing: -0.01em;
            margin: 0 0 12px;
          }
          .nf-meta { font: 13px -apple-system, sans-serif; opacity: 0.6; }
          .nf-empty { opacity: 0.6; }
          img, video, iframe {
            max-width: 100%;
            height: auto;
            border-radius: 12px;
          }
          figure { margin: 20px 0; }
          figcaption { font: 12px -apple-system, sans-serif; opacity: 0.6; margin-top: 6px; }
          h2, h3, h4 { font-family: \(titleFont); line-height: 1.25; margin-top: 1.6em; }
          a { color: #0a84ff; color: -apple-system-control-accent; text-decoration-color: rgba(127, 127, 127, 0.5); }
          pre, code {
            font-family: ui-monospace, SFMono-Regular, monospace;
            font-size: 0.85em;
          }
          pre {
            overflow-x: auto;
            background: rgba(127, 127, 127, 0.12);
            padding: 12px;
            border-radius: 10px;
          }
          blockquote {
            margin: 16px 0;
            padding-left: 16px;
            border-left: 3px solid rgba(127, 127, 127, 0.4);
            opacity: 0.85;
          }
        \(extra)
        </style>
        </head>
        <body><div class="nf-page">\(html)</div></body>
        </html>
        """
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastHTML: String?

        // Open links in the default browser instead of navigating
        // the reader pane away from the article.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {

            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url {
                // Never navigate the reader pane away from the article.
                // Hand web and mail links to the system; ignore everything else.
                if let scheme = url.scheme?.lowercased(),
                   ["http", "https", "mailto"].contains(scheme) {
                    NSWorkspace.shared.open(url)
                }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
