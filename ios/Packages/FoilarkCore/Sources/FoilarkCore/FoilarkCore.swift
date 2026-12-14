// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Pure Swift core of Foilark: Foundation only, builds and tests on Linux (ADR 0017).
public enum FoilarkCore {
    /// Marketing version of the iOS app. Keep in sync with `MARKETING_VERSION` in `ios/project.yml`.
    public static let version = "0.2.1"
}
