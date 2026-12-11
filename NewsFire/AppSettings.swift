//
//  AppSettings.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation

enum RowDisplay: String, CaseIterable, Identifiable {
    case compact    // title only
    case detailed   // title + preview

    var id: String { rawValue }

    var label: String {
        switch self {
            case .compact  :  return "Title only"
            case .detailed : return "Title + preview"
        }
    }
}

enum AppSettings {
    private static let rowDisplayKey: String = "rowDisplay"

    static var rowDisplay: RowDisplay {
        get {
            let raw: String? = UserDefaults.standard.string(forKey: rowDisplayKey)
            return raw.flatMap(RowDisplay.init(rawValue:)) ?? .detailed
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: rowDisplayKey)
        }
    }
}
