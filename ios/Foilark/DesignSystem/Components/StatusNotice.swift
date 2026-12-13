// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit

/// How a `StatusNotice` reads: plain information, something to check, or something that failed.
enum NoticeTone: Sendable {
    case info, warning, error
}

/// A short message in a tinted box, with an optional action, e.g. "Download failed. Try again". Warnings and errors
/// are announced by VoiceOver when they appear (`announce`; also for information that is the result of something the
/// user just started, #250). The tint is never the only signal: the text says what happened.
struct StatusNotice: View {
    private let text: String
    private let tone: NoticeTone
    private let actionLabel: String?
    private let announce: Bool
    private let onAction: () -> Void

    init(
        _ text: String,
        tone: NoticeTone = .info,
        actionLabel: String? = nil,
        announce: Bool? = nil,
        onAction: @escaping () -> Void = {}
    ) {
        self.text = text
        self.tone = tone
        self.actionLabel = actionLabel
        self.announce = announce ?? (tone != .info)
        self.onAction = onAction
    }

    private var colors: (container: Color, content: Color) {
        switch tone {
        case .info: return (Pearl.surfaceContainer, Pearl.onSurface)
        case .warning: return (Pearl.tertiaryContainer, Pearl.onTertiaryContainer)
        case .error: return (Pearl.errorContainer, Pearl.onErrorContainer)
        }
    }

    var body: some View {
        let palette = self.colors
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(text)
                .pearlText(.bodyMedium)
                .foregroundStyle(palette.content)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let actionLabel {
                Button(action: onAction) {
                    Text(actionLabel).pearlText(.labelLarge)
                }
                .buttonStyle(PearlTextButtonStyle(tint: palette.content))
                .focusEffectDisabled()
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.container, in: RoundedRectangle.pearl(PearlShapes.medium))
        .accessibilityElement(children: .contain)
        .onAppear {
            if announce {
                UIAccessibility.post(notification: .announcement, argument: text)
            }
        }
    }
}
