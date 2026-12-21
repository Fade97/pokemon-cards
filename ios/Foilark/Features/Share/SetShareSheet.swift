// SPDX-License-Identifier: GPL-3.0-or-later
import Observation
import SwiftUI

// Port of `SetShareSheet` in android `ui/collections/SetShareViews.kt` and of `ShareImagePreview` / `ShareImageButton`
// in `ui/share/ShareImages.kt` (#170, #250).

/// What the share sheet holds: the data, the tab (slot map or missing list), the numbers toggle and the share state.
@MainActor
@Observable
final class SetShareModel {
    let data: SetShareData
    private(set) var tab: SetShareTab = .map
    var numbersShown = false
    /// How many numbers the missing-list image fits, as measured when it is laid out (#250); -1 until then.
    private(set) var fitted = -1
    private(set) var sharing = false
    private(set) var failed = false
    /// Set while the system share sheet is open.
    var items: ShareItems?

    private let render: @MainActor (SetShareData, SetShareTab) throws -> Data
    private let directory: URL

    init(
        data: SetShareData,
        directory: URL = FileManager.default.temporaryDirectory,
        render: @escaping @MainActor (SetShareData, SetShareTab) throws -> Data = { data, tab in
            try ShareImageRenderer.png(of: SetShareImage(data: data, tab: tab))
        }
    ) {
        self.data = data
        self.directory = directory
        self.render = render
    }

    var caption: SetShare.Caption { SetShare.caption(data, tab: tab, fitted: fitted) }
    var description: String { SetShareLabels.description(data, tab: tab) }
    var fileName: String { SetShare.fileName(data, tab: tab) }
    var hasNumbers: Bool { SetShare.hasNumbers(data, tab: tab) }
    var listsOwned: Bool { SetShare.listsOwned(data, tab: tab) }
    var showsTextAction: Bool { tab == .missing && !data.missingLines.isEmpty }

    /// A new tab starts at its preview, with the numbers closed (#250).
    func select(_ tab: SetShareTab) {
        guard tab != self.tab else { return }
        self.tab = tab
        numbersShown = false
    }

    func reportFitted(_ count: Int) {
        if fitted != count { fitted = count }
    }

    /// Renders the image of the current tab to a 1080 × 1920 PNG and opens the share sheet; nothing is uploaded. A
    /// failure is said under the button instead of nothing happening.
    func shareImage() {
        guard !sharing else { return }
        sharing = true
        failed = false
        defer { sharing = false }
        do {
            let png = try render(data, tab)
            items = .image(try ImageShare.write(png, name: fileName, in: directory))
        } catch {
            failed = true
        }
    }

    /// The missing list as text to paste into a trade chat (#170).
    func shareText() {
        items = .text(SetShareLabels.checklistText(data))
    }
}

/// Share a set (#170): the slot map ("these are my last nine") or the missing list, as an image as it will be posted,
/// and the missing list also as plain text to paste into a trade chat. No card art (ADR 0009), nothing uploaded.
///
/// Opened with the set's id and the languages chosen on the set screen (`setShareSheet(isPresented:setId:languages:)`),
/// or with the data itself.
struct SetShareSheet: View {
    private let setId: String?
    private let languages: [String]
    private let source: (any SetShareSource)?
    private let onDone: (() -> Void)?

    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(\.setShareSource) private var environmentSource
    @Environment(\.dismiss) private var dismiss
    @State private var model: SetShareModel?
    @State private var unknown = false

    /// `languages` are the languages chosen on the set screen, empty for all; `source` overrides where the set is read from.
    init(setId: String, languages: [String] = [], source: (any SetShareSource)? = nil, onDone: (() -> Void)? = nil) {
        self.setId = setId
        self.languages = languages
        self.source = source
        self.onDone = onDone
        _model = State(initialValue: nil)
    }

    init(data: SetShareData, onDone: (() -> Void)? = nil) {
        setId = nil
        languages = []
        source = nil
        self.onDone = onDone
        _model = State(initialValue: SetShareModel(data: data))
    }

    private func close() {
        if let onDone { onDone() } else { dismiss() }
    }

    var body: some View {
        Group {
            if let model {
                SetShareSheetContent(model: model, onDone: close)
            } else if unknown {
                VStack(spacing: Spacing.lg) {
                    Text("share_failed")
                        .pearlText(.bodyMedium)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                    TextAction(String(localized: "receipt_close"), action: close)
                }
                .padding(Spacing.gutter)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Pearl.background)
        .task(id: setId) {
            guard model == nil, let setId else { return }
            let resolved = source ?? environmentSource ?? container?.setShareSource
            if let data = await resolved?.load(setId: setId, languages: languages) {
                model = SetShareModel(data: data)
            } else {
                unknown = true
            }
        }
    }
}

extension View {
    /// Presents the share sheet of a set: `setId` and the `languages` chosen on the set screen (empty for all).
    func setShareSheet(
        isPresented: Binding<Bool>, setId: String, languages: [String] = [], source: (any SetShareSource)? = nil
    ) -> some View {
        sheet(isPresented: isPresented) {
            SetShareSheet(setId: setId, languages: languages, source: source) { isPresented.wrappedValue = false }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Pearl.background)
                .presentationCornerRadius(PearlShapes.extraLarge)
        }
    }
}

// MARK: Content

private struct HeaderHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct FooterHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private extension View {
    /// Reports this view's height up to `key`.
    func measuredHeight<Key: PreferenceKey>(_ key: Key.Type) -> some View where Key.Value == CGFloat {
        background(GeometryReader { proxy in Color.clear.preference(key: key, value: proxy.size.height) })
    }
}

/// The sheet's content: the heading, tabs, preview and numbers scroll; caption and actions stay in a footer, whole at any
/// text size. The preview is sized to the room the sheet actually has above the footer, measured, not a share of the
/// window, so nothing in view is cut (#250).
struct SetShareSheetContent: View {
    @Bindable var model: SetShareModel
    let onDone: () -> Void
    /// Lays the content out at full height without a scroll view, for `ImageRenderer`: `width` and `room` are then given.
    var scrollable = true
    var fixedWidth: CGFloat = 393
    var fixedRoom: CGFloat = 560

    @State private var headerHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The smallest the share preview gets on a very short window: still a recognisable picture.
    private static let previewMin: CGFloat = 160

    var body: some View {
        Group {
            if scrollable {
                GeometryReader { proxy in
                    VStack(spacing: 0) {
                        ScrollViewReader { scroll in
                            ScrollView {
                                main(width: proxy.size.width, previewMax: previewMax(room: proxy.size.height - footerHeight))
                                    .onChange(of: model.numbersShown) { _, shown in
                                        // Opened, the numbers come into view at once instead of waiting below the fold (#250).
                                        if shown { withPearlAnimation(reduced: reduceMotion) { scroll.scrollTo(Self.numbersId, anchor: .top) } }
                                    }
                                    .onChange(of: model.tab) { _, _ in scroll.scrollTo(Self.topId, anchor: .top) }
                            }
                        }
                        footer
                    }
                }
            } else {
                VStack(spacing: 0) {
                    main(width: fixedWidth, previewMax: fixedRoom)
                    footer
                }
            }
        }
        .onPreferenceChange(HeaderHeightKey.self) { headerHeight = $0 }
        .onPreferenceChange(FooterHeightKey.self) { footerHeight = $0 }
        .onChange(of: model.failed) { _, failed in
            if failed { AccessibilityNotification.Announcement(String(localized: "share_failed")).post() }
        }
    }

    /// The room above the footer less the heading, tabs and gaps (`ShareImagePreview`'s `maxHeight`, #250).
    private func previewMax(room: CGFloat) -> CGFloat {
        max(Self.previewMin, room - headerHeight - Spacing.lg - Spacing.md - Spacing.sm)
    }

    private static let topId = "share-top"
    private static let numbersId = "share-numbers"

    private func main(width: CGFloat, previewMax: CGFloat) -> some View {
        VStack(spacing: Spacing.md) {
            VStack(spacing: Spacing.md) {
                Text("set_share_title")
                    .pearlText(.titleLarge)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                ShareViewSwitch(
                    labels: [
                        model.data.completedOn != nil ? String(localized: "set_share_certificate") : String(localized: "set_share_map"),
                        String(localized: "set_share_missing"),
                    ],
                    selectedIndex: model.tab.rawValue,
                    onSelect: { model.select(SetShareTab(rawValue: $0) ?? .map) }
                )
            }
            .id(Self.topId)
            .measuredHeight(HeaderHeightKey.self)
            ShareImagePreview(
                description: model.description,
                availableWidth: width - 2 * Spacing.gutter,
                maxHeight: previewMax
            ) {
                SetShareImage(data: model.data, tab: model.tab, onFitted: { [model] in model.reportFitted($0) })
            }
            // The image's numbers are small in the preview: on request the same numbers as app text, at the system
            // text size, in groups VoiceOver can step through (#250).
            if model.numbersShown {
                ImageNumbers(data: model.data, tab: model.tab).id(Self.numbersId)
            }
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.top, Spacing.lg)
        .padding(.bottom, Spacing.sm)
    }

    /// The slot map has numbers only; the missing list has names while they fit (#218), numbers when there are more, and
    /// when not all of them fit it says how many it shows and that the text has them all (#221, #250).
    private var footer: some View {
        VStack(spacing: Spacing.sm) {
            Text(verbatim: SetShareLabels.caption(model.caption, data: model.data))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .accessibilityLabel(
                    model.caption == .mapLanguages ? String(localized: "set_share_map_no_art") : SetShareLabels.caption(model.caption, data: model.data)
                )
            if model.hasNumbers {
                // Says which list it opens, owned or missing, by the same rule that picks it (#250).
                TextAction(SetShareLabels.numbersToggle(ownedList: model.listsOwned, shown: model.numbersShown)) {
                    model.numbersShown.toggle()
                }
            }
            VStack(spacing: Spacing.sm) {
                VStack(spacing: 0) {
                    PrimaryButton(String(localized: "set_share_image"), enabled: !model.sharing, fillWidth: true) {
                        model.shareImage()
                    }
                    if model.failed {
                        Text("share_failed")
                            .pearlText(.bodySmall)
                            .foregroundStyle(Pearl.error)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.top, Spacing.xs)
                    }
                }
                if model.showsTextAction {
                    SecondaryButton(String(localized: "set_share_text"), fillWidth: true) { model.shareText() }
                }
                TextAction(String(localized: "receipt_close"), action: onDone)
            }
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.lg)
        .frame(maxWidth: .infinity)
        .background(Pearl.background)
        .measuredHeight(FooterHeightKey.self)
        .sheet(item: $model.items) { shared in
            ActivityView(items: shared.items).presentationDetents([.medium, .large])
        }
    }
}

// MARK: Preview

/// The image as it will be posted, scaled down to the available width. It is laid out at its own size and only drawn
/// smaller, so the PNG depends on neither the phone's width nor its scale (`ShareImagePreview`). VoiceOver reads
/// `description` instead of the picture.
struct ShareImagePreview<Content: View>: View {
    let description: String
    let availableWidth: CGFloat
    let maxHeight: CGFloat
    private let content: Content

    init(description: String, availableWidth: CGFloat, maxHeight: CGFloat, @ViewBuilder content: () -> Content) {
        self.description = description
        self.availableWidth = availableWidth
        self.maxHeight = maxHeight
        self.content = content()
    }

    /// The width the preview is drawn at: at most the page, the room, and the width its height allows.
    static func shownWidth(availableWidth: CGFloat, maxHeight: CGFloat) -> CGFloat {
        min(availableWidth, ShareImageSize.width, maxHeight * (ShareImageSize.width / ShareImageSize.height))
    }

    var body: some View {
        let shown = max(Self.shownWidth(availableWidth: availableWidth, maxHeight: maxHeight), 1)
        let height = shown * (ShareImageSize.height / ShareImageSize.width)
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        content
            .frame(width: ShareImageSize.width, height: ShareImageSize.height)
            .scaleEffect(shown / ShareImageSize.width, anchor: .topLeading)
            .frame(width: shown, height: height, alignment: .topLeading)
            // Clipped to the rounded frame: the posted PNG has square corners, the preview must not show them.
            .clipShape(shape)
            .overlay(shape.strokeBorder(Pearl.outlineVariant, lineWidth: 1))
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description)
    }
}

// MARK: Numbers

/// The numbers toggle: the image's numbers as wrapping app text. The slot map lists the shorter of its owned and missing
/// numbers, the missing list all missing ones; wishlist numbers carry the star. Ten to a group, each its own VoiceOver
/// stop, so a slot can be checked without zooming into the preview (#250).
private struct ImageNumbers: View {
    let data: SetShareData
    let tab: SetShareTab

    var body: some View {
        let owned = SetShare.listsOwned(data, tab: tab)
        let numbers = owned ? SetShare.ownedNumbers(data) : SetShare.missingNumbers(data)
        if !numbers.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                heading(String(format: owned ? String(localized: "set_share_numbers_owned") : String(localized: "set_share_numbers_missing"), numbers.count))
                groups(numbers)
                let wanted = SetShare.wantedNumbers(data)
                if tab == .map && !wanted.isEmpty {
                    heading(String(format: String(localized: "set_share_numbers_wanted"), wanted.count)).padding(.top, Spacing.xs)
                    groups(wanted)
                } else if tab == .missing && data.anyWanted {
                    Text("set_share_wanted_note").pearlText(.bodySmall).foregroundStyle(Pearl.onSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(verbatim: text).pearlText(.titleSmall).accessibilityAddTraits(.isHeader)
    }

    private func groups(_ numbers: [String]) -> some View {
        let chunks = stride(from: 0, to: numbers.count, by: SetShare.numberGroup).map {
            Array(numbers[$0..<min($0 + SetShare.numberGroup, numbers.count)])
        }
        return ForEach(Array(chunks.enumerated()), id: \.offset) { _, group in
            Text(verbatim: group.joined(separator: ", "))
                .pearlText(.bodyMedium)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Tab switch

/// A switch between a few views of one screen (#164, Android `ViewSwitch`): Pearl's segmented buttons, the selected one
/// with a sea-glass outline and text on the selection tint, the rest a quiet outline; no animation. Each segment is at
/// least 48 pt high; labels wrap at large text sizes, and all segments then grow to the tallest.
private struct ShareViewSwitch: View {
    let labels: [String]
    let selectedIndex: Int
    let onSelect: (Int) -> Void

    var body: some View {
        // Overlapped by spacing rather than offsets, so the last segment still ends on the gutter (#221).
        HStack(spacing: -1) {
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                segment(index: index, label: label)
                    .zIndex(index == selectedIndex ? 1 : 0)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func shape(_ index: Int) -> UnevenRoundedRectangle {
        let radius = PearlShapes.medium
        return UnevenRoundedRectangle(
            topLeadingRadius: index == 0 ? radius : 0,
            bottomLeadingRadius: index == 0 ? radius : 0,
            bottomTrailingRadius: index == labels.count - 1 ? radius : 0,
            topTrailingRadius: index == labels.count - 1 ? radius : 0,
            style: .circular
        )
    }

    private func segment(index: Int, label: String) -> some View {
        let selected = index == selectedIndex
        let outline = shape(index)
        return Button { onSelect(index) } label: {
            Text(verbatim: label)
                .pearlText(.labelLarge)
                .foregroundStyle(selected ? Pearl.primary : Pearl.onSurface)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
                .frame(maxWidth: .infinity, minHeight: Spacing.touchTarget, maxHeight: .infinity)
                .background(selected ? Pearl.secondaryContainer : Color.clear, in: outline)
                // A thicker outline marks the selected segment, not its colour alone (#250).
                .overlay(outline.strokeBorder(selected ? Pearl.primary : Pearl.outline, lineWidth: selected ? 2 : 1))
                .contentShape(outline)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
