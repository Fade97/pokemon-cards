// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import UserNotifications

/// Pro price alerts on the card screen (#76), port of `PriceAlertsBlock` in `ui/collections/PriceAlertViews.kt`: this
/// card's alerts with delete, and a button to add one for a price the price box shows. `quotes` are those prices, main
/// market first; without any there is nothing to watch.
struct PriceAlertsBlock: View {
    let alerts: [PriceAlert]
    let quotes: [PriceQuote]
    let onCreate: (PriceQuote, AlertDirection, Int64) -> Void
    let onDelete: (String) -> Void

    @State private var draft: PriceAlertDraft?

    init(
        alerts: [PriceAlert], quotes: [PriceQuote], onCreate: @escaping (PriceQuote, AlertDirection, Int64) -> Void,
        onDelete: @escaping (String) -> Void
    ) {
        self.alerts = alerts
        self.quotes = quotes
        self.onCreate = onCreate
        self.onDelete = onDelete
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if alerts.isEmpty {
                Text(PriceLabels.string("alerts_none"))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            NotificationsOffHint(visible: !alerts.isEmpty)
            ForEach(alerts, id: \.uuid) { alert in
                PriceAlertRow(alert: alert, title: nil) { onDelete(alert.uuid) }
            }
            SecondaryButton(PriceLabels.string("alerts_add"), enabled: !quotes.isEmpty, fillWidth: true) {
                draft = PriceAlertDraft(quotes: quotes)
            }
            .padding(.top, Spacing.sm)
            if quotes.isEmpty {
                Text(PriceLabels.string("alerts_no_price"))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $draft) { opened in
            PriceAlertForm(
                draft: opened,
                onDismiss: { draft = nil },
                onConfirm: { quote, direction, threshold in
                    onCreate(quote, direction, threshold)
                    draft = nil
                }
            )
            .escapeDismisses()
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

/// "Rises to $15.00 or more", the market and printing, whether it already notified, and delete. `title` leads, e.g.
/// the card. Port of `PriceAlertRow`.
struct PriceAlertRow: View {
    let alert: PriceAlert
    let title: String?
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: 0) {
                    if let title {
                        Text(title).pearlText(.titleSmall).foregroundStyle(Pearl.onSurface)
                    }
                    Text(PriceAlertTexts.rule(alert))
                        .pearlText(title == nil ? .titleSmall : .bodyMedium)
                        .foregroundStyle(Pearl.onSurface)
                    JoinedText(parts: PriceAlertTexts.details(alert), style: .bodySmall, color: Pearl.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                PearlIconButton(.close, label: PriceLabels.string("alerts_delete"), action: onDelete)
            }
            .padding(.vertical, 6)
            Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
        }
    }
}

/// The form of a new alert (Android `PriceAlertDialog`, a sheet on iOS): which market's price to watch when both show,
/// the direction, the threshold in that market's currency, and what happens. Add stays off until the threshold is a
/// positive amount.
struct PriceAlertForm: View {
    @State private var draft: PriceAlertDraft
    private let onDismiss: () -> Void
    private let onConfirm: (PriceQuote, AlertDirection, Int64) -> Void
    @State private var market = 0
    @FocusState private var amountFocused: Bool

    init(draft: PriceAlertDraft, onDismiss: @escaping () -> Void, onConfirm: @escaping (PriceQuote, AlertDirection, Int64) -> Void) {
        _draft = State(initialValue: draft)
        _market = State(initialValue: draft.market)
        self.onDismiss = onDismiss
        self.onConfirm = onConfirm
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(PriceLabels.string("alerts_add"))
                .pearlText(.headlineSmall)
                .foregroundStyle(Pearl.onSurface)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Spacing.lg)
            if draft.quotes.count > 1 {
                Picker(PriceLabels.string("alerts_threshold"), selection: $market) {
                    ForEach(draft.quotes.indices, id: \.self) { index in
                        Text(PriceLabels.shortLabel(draft.quotes[index].source)).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                // A market choice puts that market's current price into the field.
                .onChange(of: market) { draft.selectMarket(market) }
            }
            Text(draft.currentText())
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .padding(.top, Spacing.sm)
            Picker(PriceLabels.string("alerts_title"), selection: $draft.direction) {
                ForEach(AlertDirection.allCases, id: \.self) { option in
                    Text(PriceAlertTexts.directionLabel(option)).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .padding(.top, Spacing.md)
            amountField
                .padding(.top, Spacing.md)
            Text(PriceLabels.string("alerts_dialog_hint"))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Spacing.sm)
            HStack(spacing: Spacing.sm) {
                SecondaryButton(PriceLabels.string("cancel"), action: onDismiss)
                PrimaryButton(PriceLabels.string("alerts_save"), enabled: draft.isValid, fillWidth: true) {
                    if let threshold = draft.threshold { onConfirm(draft.quote, draft.direction, threshold) }
                }
            }
            .padding(.top, Spacing.xl)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.top, Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Pearl.background)
        .tint(Pearl.primary)
    }

    /// An outlined field with its label on the edge and the currency at the end, red while the amount is unusable.
    private var amountField: some View {
        let invalid = !draft.isValid
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        return VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(PriceLabels.string("alerts_threshold"))
                .pearlText(.labelMedium)
                .foregroundStyle(invalid ? Pearl.error : amountFocused ? Pearl.primary : Pearl.onSurfaceVariant)
            HStack(spacing: Spacing.sm) {
                TextField(PriceLabels.string("alerts_threshold"), text: $draft.amount)
                    .keyboardType(.decimalPad)
                    .focused($amountFocused)
                    .pearlText(.bodyLarge)
                    .foregroundStyle(Pearl.onSurface)
                Text(draft.quote.currency)
                    .pearlText(.bodyLarge)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.lg)
            .frame(minHeight: 56)
            .overlay(
                shape.strokeBorder(
                    invalid ? Pearl.error : amountFocused ? Pearl.primary : Pearl.outline,
                    lineWidth: amountFocused || invalid ? 2 : 1
                )
            )
        }
        .accessibilityElement(children: .contain)
    }
}

/// A warning while the app may not post notifications, so alerts would stay silent; checked again whenever the app
/// comes back to the front (Android `NotificationsOffHint`, checked on resume).
struct NotificationsOffHint: View {
    let visible: Bool
    @State private var enabled = true
    @Environment(\.scenePhase) private var scenePhase

    init(visible: Bool) {
        self.visible = visible
    }

    var body: some View {
        Group {
            if visible && !enabled {
                Text(PriceLabels.string("alerts_notifications_off"))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { enabled = await AlertNotifications.enabled() }
        }
    }
}

/// The system's notification permission for price alerts (Android `PriceAlertNotifications.permitted` and the
/// permission request on the first alert).
enum AlertNotifications {
    /// False only once the user turned notifications off; before the first question they still can be allowed.
    static func enabled() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status != .denied
    }

    /// The system has not asked yet: a new alert is the moment to ask, also when restored alerts came first.
    static func undetermined() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined
    }

    /// Asks once, when the first alert is created (#76). Without it the alert still works and shows in the lists,
    /// only the notification doesn't appear.
    static func requestIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }
}
