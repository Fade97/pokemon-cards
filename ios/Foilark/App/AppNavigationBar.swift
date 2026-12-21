// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Pearl's bottom navigation (ADR 0014), port of `ui/navigation/AppNavigationBar.kt`: the page colour with a hairline
/// on top, full width. The selected tab gets the sea-glass icon on the selection pill and an ink label in the heading
/// weight; the others are muted. Selection is shown by shape, colour and weight together, never by colour alone. It
/// fills the home-indicator area below itself with the page colour, like Android pads for the gesture bar.
///
/// Measures follow Material 3's `NavigationBar`, which Android uses: 80 pt tall, a 64 × 32 pill 12 pt from the top,
/// the label 4 pt under it.
///
/// At the accessibility text sizes the items stop growing at the largest regular size, as the system tab bar does, and
/// a long press shows the icon and the whole label in the large content viewer (review d5b); up to that size the bar
/// scales as Android's does.
enum NavigationLabelSizing {
    /// The largest text size the bar and the sidebar rows grow to; beyond it the large content viewer takes over.
    static let cap: DynamicTypeSize = .xxxLarge
}
struct AppNavigationBar: View {
    let selected: TopLevelDestination
    let onSelect: (TopLevelDestination) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Pearl.outlineVariant)
                .frame(height: 1)
            HStack(spacing: 8) {
                ForEach(TopLevelDestination.allCases) { destination in
                    AppNavigationBarItem(
                        destination: destination,
                        isSelected: destination == selected,
                        onSelect: { onSelect(destination) }
                    )
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 80)
        }
        .background(Pearl.background.ignoresSafeArea(edges: .bottom))
    }
}

private struct AppNavigationBarItem: View {
    let destination: TopLevelDestination
    let isSelected: Bool
    let onSelect: () -> Void

    /// 12 pt at the default text size, the ADR 0014 floor; the label shrinks just enough to fit, never below it.
    private static let labelMinSize: CGFloat = 12
    @ScaledMetric(relativeTo: .footnote) private var labelSize: CGFloat = 13

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 4) {
                PearlIconView(destination.icon)
                    .foregroundStyle(isSelected ? Pearl.primary : Pearl.onSurfaceVariant)
                    .frame(width: 64, height: 32)
                    .background {
                        Capsule()
                            .fill(Pearl.secondaryContainer)
                            .opacity(isSelected ? 1 : 0)
                            .scaleEffect(x: isSelected ? 1 : 0.5, y: 1)
                    }
                Text(LocalizedStringKey(destination.labelKey))
                    .pearlText(isSelected ? PearlTypography.labelMedium.withWeight(PearlFonts.headingWeight) : PearlTypography.labelMedium)
                    .foregroundStyle(isSelected ? Pearl.onSurface : Pearl.onSurfaceVariant)
                    .lineLimit(1)
                    .minimumScaleFactor(min(1, Self.labelMinSize / labelSize))
            }
            .padding(.top, 12)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .dynamicTypeSize(...NavigationLabelSizing.cap)
        }
        .buttonStyle(.plain)
        .focusRing(RoundedRectangle(cornerRadius: 16), gap: -4)
        .animation(.easeOut(duration: 0.2), value: isSelected)
        .accessibilityShowsLargeContentViewer {
            PearlIconView(destination.icon)
            Text(LocalizedStringKey(destination.labelKey))
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("tab.\(destination.route)")
    }
}

/// The iPad sidebar row: the same Pearl icon and selection pill as the bottom bar, laid out as a list row. Android has
/// no tablet layout; a sidebar is the iPad idiom, so only its styling follows Pearl.
struct AppSidebarRow: View {
    let destination: TopLevelDestination
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 14) {
                PearlIconView(destination.icon)
                    .foregroundStyle(isSelected ? Pearl.primary : Pearl.onSurfaceVariant)
                Text(LocalizedStringKey(destination.labelKey))
                    .pearlText(PearlTypography.labelLarge.withWeight(isSelected ? PearlFonts.headingWeight : 500))
                    .foregroundStyle(isSelected ? Pearl.onSurface : Pearl.onSurfaceVariant)
                    .lineLimit(1)
                    // Whole, never "Collecti…": shrinks a little in a narrow sidebar instead.
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background {
                Capsule()
                    .fill(Pearl.secondaryContainer)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(Capsule())
            // Like the bottom bar: the row stops growing at the largest regular size; the large content viewer shows
            // the label at the accessibility sizes.
            .dynamicTypeSize(...NavigationLabelSizing.cap)
        }
        .buttonStyle(.plain)
        .focusRing(Capsule(), gap: 2)
        .accessibilityShowsLargeContentViewer {
            PearlIconView(destination.icon)
            Text(LocalizedStringKey(destination.labelKey))
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("sidebar.\(destination.route)")
    }
}
