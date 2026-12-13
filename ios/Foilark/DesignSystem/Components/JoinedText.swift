// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit

/// The separator between the facts of a meta line: "TCGplayer market · Holo".
let PartSeparator = " · "

/// The lines of `JoinedText`: one line when it `fits`, else each group packed greedily from a new line. A "·" never ends
/// or starts a line. With `groupLines` each group always starts a line of its own. A single fact wider than the line
/// stays whole (the text view wraps it).
func joinParts(
    _ groups: [[String]],
    groupLines: Bool,
    fits: (String) -> Bool,
    separator: String = PartSeparator
) -> String {
    if !groupLines {
        let all = groups.flatMap { $0 }.joined(separator: separator)
        if fits(all) { return all }
    }
    var lines: [String] = []
    for group in groups {
        var line = ""
        for part in group {
            let longer = line.isEmpty ? part : line + separator + part
            if line.isEmpty || fits(longer) {
                line = longer
            } else {
                lines.append(line)
                line = part
            }
        }
        if !line.isEmpty { lines.append(line) }
    }
    return lines.joined(separator: "\n")
}

/// Facts of a meta line joined with " · " as far as they fit the width, then on the next line, so a "·" never ends or
/// starts a line at any text size or screen width (#250). `groups` are facts that belong together (where a copy is,
/// where it came from): when the whole line does not fit, each group starts a line of its own; with `groupLines` they
/// always do. A single fact wider than the line wraps as text does.
struct JoinedText: View {
    private let groups: [[String]]
    private let style: PearlTextStyle
    private let color: Color
    private let alignment: TextAlignment
    private let groupLines: Bool
    private let separator: String
    @State private var width: CGFloat?
    @ScaledMetric private var size: CGFloat

    init(
        groups: [[String]],
        style: PearlTextStyle = .bodyMedium,
        color: Color = Pearl.onSurface,
        alignment: TextAlignment = .leading,
        groupLines: Bool = false,
        separator: String = PartSeparator
    ) {
        self.groups = groups
        self.style = style
        self.color = color
        self.alignment = alignment
        self.groupLines = groupLines
        self.separator = separator
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.scale.textStyle)
    }

    /// `JoinedText` for facts without groups: as many on a line as fit.
    init(
        parts: [String],
        style: PearlTextStyle = .bodyMedium,
        color: Color = Pearl.onSurface,
        alignment: TextAlignment = .leading,
        separator: String = PartSeparator
    ) {
        self.init(groups: [parts], style: style, color: color, alignment: alignment, separator: separator)
    }

    private var frameAlignment: Alignment {
        switch alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func text(forWidth available: CGFloat?) -> String {
        let cleaned = groups.map { $0.filter { !$0.isEmpty } }.filter { !$0.isEmpty }
        guard let available else {
            return cleaned.flatMap { $0 }.joined(separator: separator)
        }
        let font = style.uiFont(scaledSize: size)
        let kern = style.tracking * size
        let fits = { (line: String) -> Bool in
            let measured = (line as NSString).size(withAttributes: [.font: font, .kern: kern]).width
            return measured <= available
        }
        return joinParts(cleaned, groupLines: groupLines, fits: fits, separator: separator)
    }

    var body: some View {
        Text(verbatim: text(forWidth: width))
            .pearlText(style)
            .foregroundStyle(color)
            .multilineTextAlignment(alignment)
            // Its full height for the lines it wraps to, so nothing below (a divider) is drawn over.
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: frameAlignment)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                width = newWidth
            }
    }
}
