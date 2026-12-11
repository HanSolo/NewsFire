//
//  FlameMark.swift
//  NewsFire
//
//  The NewsFire flame as vector shapes (from the app icon), so it can be drawn
//  at any size in the app and in the widget without an image asset.
//  This file exists twice (NewsFire/Design and Widget); keep both identical.
//

import SwiftUI

/// Outer flame, in the icon's 1024 x 1024 coordinate space.
struct FlameOuterShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s: CGFloat = min(rect.width, rect.height) / 1024
        let dx: CGFloat = rect.midX - 512 * s, dy: CGFloat = rect.midY - 512 * s
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: dx + x * s, y: dy + y * s) }
        var p: Path = Path()
        p.move(to: P(520, 120))
        p.addCurve(to: P(744, 492), control1: P(548, 250), control2: P(700, 322))
        p.addCurve(to: P(512, 884), control1: P(786, 652), control2: P(700, 848))
        p.addCurve(to: P(280, 492), control1: P(324, 848), control2: P(238, 652))
        p.addCurve(to: P(380, 270), control1: P(304, 400), control2: P(358, 360))
        p.addCurve(to: P(452, 412), control1: P(430, 306), control2: P(452, 360))
        p.addCurve(to: P(520, 120), control1: P(508, 356), control2: P(536, 246))
        p.closeSubpath()
        return p
    }
}

/// Inner (yellow) flame.
struct FlameInnerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s: CGFloat = min(rect.width, rect.height) / 1024
        let dx: CGFloat = rect.midX - 512 * s, dy: CGFloat = rect.midY - 512 * s
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: dx + x * s, y: dy + y * s) }
        var p: Path = Path()
        p.move(to: P(512, 428))
        p.addCurve(to: P(636, 664), control1: P(534, 508), control2: P(626, 548))
        p.addCurve(to: P(512, 838), control1: P(644, 760), control2: P(586, 826))
        p.addCurve(to: P(388, 664), control1: P(438, 826), control2: P(380, 760))
        p.addCurve(to: P(512, 428), control1: P(398, 584), control2: P(484, 536))
        p.closeSubpath()
        return p
    }
}

/// Just the flame, no background. Fills a square; the flame itself is about 54 % wide and 75 % tall.
struct FlameMark: View {
    var body: some View {
        ZStack {
            FlameOuterShape()
                .fill(LinearGradient(stops: [
                    .init(color: Color(red: 255/255, green: 122/255, blue: 26/255), location: 0),
                    .init(color: Color(red: 255/255, green: 74/255,  blue: 43/255), location: 0.55),
                    .init(color: Color(red: 212/255, green: 20/255,  blue: 90/255), location: 1)
                ], startPoint: UnitPoint(x: 0.5, y: 120.0/1024), endPoint: UnitPoint(x: 0.5, y: 884.0/1024)))
            FlameInnerShape()
                .fill(LinearGradient(colors: [
                    Color(red: 255/255, green: 242/255, blue: 168/255),
                    Color(red: 255/255, green: 181/255, blue: 46/255)
                ], startPoint: UnitPoint(x: 0.5, y: 428.0/1024), endPoint: UnitPoint(x: 0.5, y: 838.0/1024)))
        }
    }
}

/// The app icon redrawn in SwiftUI: dark rounded tile, warm glow, flame.
struct AppIconTile: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
                .fill(LinearGradient(colors: [
                    Color(red: 38/255, green: 43/255, blue: 82/255),
                    Color(red: 12/255, green: 15/255, blue: 36/255)
                ], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
                .fill(RadialGradient(colors: [
                    Color(red: 255/255, green: 90/255, blue: 43/255).opacity(0.45),
                    Color(red: 255/255, green: 90/255, blue: 43/255).opacity(0)
                ], center: UnitPoint(x: 0.5, y: 0.62), startRadius: 0, endRadius: size * 0.5))
            FlameMark()
                .padding(size * 0.02)
        }
        .frame(width: size, height: size)
    }
}
