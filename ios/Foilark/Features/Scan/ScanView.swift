// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/scan/ScanScreen.kt` (route `scan/home`). Replaced by the Scan feature.
struct ScanView: View {
    var body: some View {
        ComingSoonView(title: Text("scan_title"), links: links)
    }

    private var links: [ComingSoonView.Link] {
        var links = [ComingSoonView.Link(label: "Review", route: .review)]
        #if DEBUG
        links.append(.init(label: "Recognition lab", route: .lab))
        #endif
        return links
    }
}
