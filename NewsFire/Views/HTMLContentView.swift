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

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Feed content is untrusted: never run scripts from it.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView       = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator

        // Neutral background that follows the system appearance.
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        // Only reload when the content actually changed — otherwise
        // every SwiftUI redraw would reload the page and flicker images.
        guard context.coordinator.lastHTML != html else { return }
        context.coordinator.lastHTML = html
        nsView.loadHTMLString(Self.wrap(html: html), baseURL: baseURL)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    // MARK: - HTML wrapper

    private static func wrap(html: String) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http: data:; media-src https: http:; style-src 'unsafe-inline'; frame-src https://www.youtube.com https://www.youtube-nocookie.com https://player.vimeo.com">
        <style>
          :root { color-scheme: light dark; }
          html, body {
            margin: 0;
            padding: 12px 16px;
            background: transparent;
            font-family: -apple-system, BlinkMacSystemFont, sans-serif;
            font-size: 15px;
            line-height: 1.55;
            word-wrap: break-word;
            overflow-wrap: break-word;
          }
          img, video, iframe {
            max-width: 100%;
            height: auto;
            border-radius: 6px;
          }
          a { color: inherit; }
          pre, code {
            font-family: ui-monospace, SFMono-Regular, monospace;
            font-size: 13px;
          }
          pre {
            overflow-x: auto;
            background: rgba(127, 127, 127, 0.12);
            padding: 10px;
            border-radius: 6px;
          }
          blockquote {
            margin: 8px 0;
            padding-left: 12px;
            border-left: 3px solid rgba(127, 127, 127, 0.4);
          }
        </style>
        </head>
        <body>\(html)</body>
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
