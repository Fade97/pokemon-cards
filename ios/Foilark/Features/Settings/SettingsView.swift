// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/settings/SettingsScreen.kt` (route `settings/home`). Replaced by the Settings feature.
struct SettingsView: View {
    var body: some View {
        ComingSoonView(title: Text("nav_settings"), links: links)
    }

    private var links: [ComingSoonView.Link] {
        var links: [ComingSoonView.Link] = [
            .init(label: "Contribute scans", route: .consent),
            .init(label: "My contributions", route: .contributions),
            .init(label: "Open-source licenses", route: .licenses),
        ]
        #if DEBUG
        links.append(.init(label: "Design system", route: .design))
        #endif
        return links
    }
}
