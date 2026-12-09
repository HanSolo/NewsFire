//
//  ArticleDetailView.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftUI
import SwiftData


struct ArticleDetailView: View {
    let article: Article

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 12)

            Divider()

            content

            Divider()

            footer
                .padding(.horizontal, 28)
                .padding(.vertical, 10)
        }
        .frame(minWidth: 420, minHeight: 300)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(article.title)
                .font(.largeTitle.bold())
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                if let author = article.author, !author.isEmpty {
                    Text(author)
                }
                if let published = article.published {
                    Text(published,
                         format: Date.FormatStyle(date: .abbreviated, time: .omitted))
                    Text(published,
                         format: Date.FormatStyle(time: .shortened))
                }
                if let feedTitle = article.feed?.title {
                    Text(feedTitle)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let html = article.contentHTML, !html.isEmpty {
            HTMLContentView(html: html, baseURL: article.feed?.siteURL)
        } else if let summary = article.summary, !summary.isEmpty {
            // Many feeds only publish a summary — render it as HTML too,
            // since it's frequently markup rather than plain text.
            HTMLContentView(html: summary, baseURL: article.feed?.siteURL)
                .frame(minHeight: 80)
        } else {
            Text("This feed did not include article content.")
                .foregroundStyle(.secondary)
                .padding(28)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let link = article.link {
            Link(destination: link) {
                Label("Open Original Article", systemImage: "safari")
            }
            .buttonStyle(.bordered)
        }
    }
}


