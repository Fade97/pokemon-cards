// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Placeholder body of a screen not ported yet: its title, "Coming soon", the route's parameters, and links to the
/// screens it opens so the app is navigable end to end. Feature agents replace the stub views that use it.
struct ComingSoonView: View {
    struct Link: Identifiable {
        let label: String
        let route: AppRoute
        var id: String { route.path }
    }

    let title: Text
    var parameters: [(name: String, value: String)] = []
    var links: [Link] = []
    /// Buttons for what a link can't do (hand a result back, switch tabs).
    var actions: [(label: String, perform: () -> Void)] = []

    var body: some View {
        List {
            Section {
                Text(verbatim: "Coming soon")
                    .font(.headline)
                    .foregroundStyle(Pearl.ink)
                    .accessibilityIdentifier("comingSoon")
                ForEach(parameters.indices, id: \.self) { index in
                    LabeledContent(parameters[index].name) {
                        Text(verbatim: parameters[index].value)
                            .foregroundStyle(Pearl.sub)
                            .textSelection(.enabled)
                    }
                }
            }
            if !links.isEmpty || !actions.isEmpty {
                Section {
                    ForEach(links) { link in
                        NavigationLink(value: link.route) {
                            Text(verbatim: link.label)
                        }
                    }
                    ForEach(actions.indices, id: \.self) { index in
                        Button {
                            actions[index].perform()
                        } label: {
                            Text(verbatim: actions[index].label)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Pearl.paper)
        .navigationTitle(title)
    }
}
