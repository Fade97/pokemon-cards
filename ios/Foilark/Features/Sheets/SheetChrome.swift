// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit

// The shared frame of Pearl's bottom sheets (Android `ModalBottomSheet` with `skipPartiallyExpanded`): 22 pt top
// corners on the low surface container, a drag handle, and a height that follows the content up to the full screen.
// Android never rests half way, so there is one detent: the content's height, or the whole sheet while the keyboard
// is up or the content is taller than the screen.

/// Set while a screen is drawn for `ImageRenderer`, which cannot draw scroll views or platform text fields: the sheet
/// then lays out at full height and the fields draw their text as plain text.
private struct SheetSnapshotKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var sheetSnapshot: Bool {
        get { self[SheetSnapshotKey.self] }
        set { self[SheetSnapshotKey.self] = newValue }
    }
}

private struct SheetHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

extension View {
    /// Reports this view's height to `sheetFitted`. Several reporters add up (the scrolling column and the footer).
    func reportsSheetHeight() -> some View {
        background(GeometryReader { proxy in Color.clear.preference(key: SheetHeightKey.self, value: proxy.size.height) })
    }

    /// The Pearl sheet look and detents. `fitting` is the content's height as `reportsSheetHeight` summed it;
    /// `.large` always stays possible as the maximum, so a taller sheet scrolls instead of growing past the screen.
    func pearlSheet(fitting: Bool = true) -> some View {
        modifier(PearlSheetModifier(fitting: fitting))
    }
}

private struct PearlSheetModifier: ViewModifier {
    let fitting: Bool
    @State private var contentHeight: CGFloat = 0
    @State private var keyboardUp = false

    /// The home indicator below the content, which the detent's height includes (the handle's room is in the content).
    private static let chrome: CGFloat = 34

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(SheetHeightKey.self) { height in
                MainActor.assumeIsolated { contentHeight = height }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboardUp = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardUp = false
            }
            .escapeDismisses()
            .presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(PearlShapes.extraLarge)
            .presentationBackground(Pearl.surfaceContainerLow)
    }

    private var detents: Set<PresentationDetent> {
        guard fitting, !keyboardUp, contentHeight > 0 else { return [.large] }
        return [.height(contentHeight + Self.chrome)]
    }
}

/// A sheet drawn on its own for screenshots and previews: the surface, the corners and the handle that `.sheet`
/// draws around the content on a phone.
struct SheetPreviewFrame<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Pearl.onSurfaceVariant.opacity(0.4))
                .frame(width: 32, height: 4)
                .padding(.vertical, Spacing.md)
            content
        }
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: PearlShapes.extraLarge, bottomLeadingRadius: 0,
                bottomTrailingRadius: 0, topTrailingRadius: PearlShapes.extraLarge
            )
            .fill(Pearl.surfaceContainerLow)
        )
        .environment(\.sheetSnapshot, true)
    }
}

/// A heading of a sheet; the screen reader announces it as one.
struct SheetTitle: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .pearlText(.headlineSmall)
            .foregroundStyle(Pearl.onSurface)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A field's label above its chips, switch or photo (`FieldLabel`): 16 pt of room above, the title-small style.
struct SheetFieldLabel: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .pearlText(.titleSmall)
            .foregroundStyle(Pearl.onSurface)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Spacing.md)
    }
}

/// Chips that wrap onto further lines (`FlowRow(horizontalArrangement = spacedBy(sm))`). The chips are 48 pt touch
/// targets, so the lines need no gap of their own.
struct SheetChipFlow<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        FlowLayout(spacing: Spacing.sm, lineSpacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The bottom of a sheet scrolls or not: `ImageRenderer` draws no scroll views.
struct SheetScroll<Content: View>: View {
    private let content: Content
    @Environment(\.sheetSnapshot) private var snapshot

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        if snapshot {
            content
        } else {
            ScrollView {
                content
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
