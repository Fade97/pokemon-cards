// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The Pearl outline icon set (ADR 0014): 24 pt grid, 1.7 stroke, round caps and joins. Same geometry as the Android
/// vector drawables `res/drawable/ic_*.xml`; screens pick from these, not from other icon sets. Tinted by the
/// foreground style of the surrounding view.
enum PearlIcon: CaseIterable, Sendable {
    case navScan, navCollections, navSearch, navSettings
    case add, remove, close, arrowBack
    case chevronRight, check, undo, pause
    case play, onDevice, foilarkMark
    case expandView, openInNew, expandMore

    /// Path data in the 24 × 24 viewport.
    var pathData: [String] {
        switch self {
        case .navScan:
            return ["M8,3H5a2,2 0,0 0,-2 2v3M16,3h3a2,2 0,0 1,2 2v3M3,16v3a2,2 0,0 0,2 2h3M16,21h3a2,2 0,0 0,2 -2v-3M7,12h10"]
        case .navCollections:
            return [
                "M6,5h8a2,2 0,0 1,2 2v11a2,2 0,0 1,-2 2h-8a2,2 0,0 1,-2 -2v-11a2,2 0,0 1,2 -2z",
                "M8,3l10,-1a2,2 0,0 1,2 2v12M8,9h4M8,13h4",
            ]
        case .navSearch:
            return ["M4,10.5a6.5,6.5 0,1 0,13 0a6.5,6.5 0,1 0,-13 0z", "M16,16l5,5"]
        case .navSettings:
            return [
                "M9,12a3,3 0,1 0,6 0a3,3 0,1 0,-6 0z",
                "M12,3v2.5M12,18.5V21M3,12h2.5M18.5,12H21M5.6,5.6l1.8,1.8M16.6,16.6l1.8,1.8M5.6,18.4l1.8,-1.8M16.6,7.4l1.8,-1.8",
                "M5.7,12a6.3,6.3 0,1 0,12.6 0a6.3,6.3 0,1 0,-12.6 0z",
            ]
        case .add: return ["M12,5v14M5,12h14"]
        case .remove: return ["M5,12h14"]
        case .close: return ["M6,6l12,12M18,6L6,18"]
        case .arrowBack: return ["M20,12H6M13,5l-7,7 7,7"]
        case .chevronRight: return ["M9,5l7,7 -7,7"]
        case .check: return ["M5,12l4,4L19,6"]
        case .undo: return ["M9,4L4,9l5,5", "M4,9h9.5a5.5,5.5 0,0 1,0 11H11"]
        case .pause: return ["M9,5v14M15,5v14"]
        case .play: return ["M8,4l12,8 -12,8z"]
        case .onDevice:
            return ["M8,3h8a2,2 0,0 1,2 2v14a2,2 0,0 1,-2 2h-8a2,2 0,0 1,-2 -2v-14a2,2 0,0 1,2 -2z", "M9,12l2,2 4,-4M11,18h2"]
        case .foilarkMark:
            return [
                "M87.96,230H72A18,18 0 0 1 54,212V40A18,18 0 0 1 72,22H184A18,18 0 0 1 202,40V86.93A230,230 0 0 0 87.96,230ZM202,114.58V127.64A195,195 0 0 0 124.46,230H112.93A206,206 0 0 1 202,114.58ZM202,138.57V212A18,18 0 0 1 184,230H133.94A186,186 0 0 1 202,138.57Z"
            ]
        case .expandView:
            return ["M14,4h6v6", "M20,4l-6.5,6.5", "M10,20H4v-6", "M4,20l6.5,-6.5"]
        case .openInNew:
            return ["M18,13.5V18a2,2 0,0 1,-2 2H6a2,2 0,0 1,-2 -2V8a2,2 0,0 1,2 -2h4.5", "M14.5,4H20v5.5", "M11,13l9,-9"]
        case .expandMore: return ["M7,10l5,5l5,-5"]
        }
    }

    /// The mark is a filled shape; all other icons are strokes.
    var isFilled: Bool { self == .foilarkMark }

    /// Icons that point in a direction mirror in right-to-left layouts (`autoMirrored` on Android).
    var mirrorsInRightToLeft: Bool {
        self == .arrowBack || self == .chevronRight || self == .openInNew
    }

    /// Outline in the 24 × 24 viewport (stroke not yet applied).
    var path: Path {
        var combined = Path()
        for data in pathData {
            combined.addPath(SVGPath.path(data))
        }
        if isFilled {
            // The group transform of `ic_foilark_mark.xml`: scale 0.10577, then translate (-1.538, -1.327).
            return combined.applying(CGAffineTransform(a: 0.10577, b: 0, c: 0, d: 0.10577, tx: -1.538, ty: -1.327))
        }
        return combined
    }
}

/// The icon scaled into its frame; stroke icons come out as outlines of 1.7 per 24 of size, so the shape fills with
/// whatever foreground style the view has.
struct PearlIconShape: Shape {
    let icon: PearlIcon

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let scaled = icon.path.applying(CGAffineTransform(scaleX: scale, y: scale))
        if icon.isFilled { return scaled }
        return scaled.strokedPath(StrokeStyle(lineWidth: 1.7 * scale, lineCap: .round, lineJoin: .round))
    }
}

/// A Pearl icon at `size` points (24 by default), decorative (no accessibility element). Tint with
/// `.foregroundStyle(...)`.
struct PearlIconView: View {
    let icon: PearlIcon
    var size: CGFloat = 24

    init(_ icon: PearlIcon, size: CGFloat = 24) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        PearlIconShape(icon: icon)
            .frame(width: size, height: size)
            .flipsForRightToLeftLayoutDirection(icon.mirrorsInRightToLeft)
            .accessibilityHidden(true)
    }
}
