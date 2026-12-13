// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit

@MainActor
final class ScanHaptics {
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private var secondPulse: Task<Void, Never>?

    func added() {
        secondPulse?.cancel()
        impact.impactOccurred()
    }

    func reveal() {
        added()
        impact.prepare()
        secondPulse = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(110))
                self?.impact.impactOccurred()
            } catch {
                // A new decision replaces the previous reveal.
            }
        }
    }
}
