//
//  NewsFireWidgetBundle.swift
//  NewsFireWidgetBundle
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import WidgetKit
import SwiftUI

@main
struct NewsFireWidgetBundle: WidgetBundle {
    var body: some Widget {
        NewsFireWidget()
        NewsFireCountsWidget()
        NewsFireStoriesWidget()
    }
}
