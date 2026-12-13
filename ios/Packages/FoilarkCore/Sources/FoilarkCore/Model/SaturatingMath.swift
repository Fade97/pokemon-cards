// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Aggregates (collection value, card counts) sum numbers that come from backups and the price API. Swift traps on
// overflow where Kotlin wraps, so a damaged file or a broken price must clamp instead of crashing the app.

extension Int64 {
    /// `self + other`, clamped to `Int64.min...Int64.max`.
    public func saturatingAdd(_ other: Int64) -> Int64 {
        let (sum, overflow) = addingReportingOverflow(other)
        if !overflow { return sum }
        return other > 0 ? .max : .min
    }

    /// `self * other`, clamped to `Int64.min...Int64.max`.
    public func saturatingMultiply(_ other: Int64) -> Int64 {
        let (product, overflow) = multipliedReportingOverflow(by: other)
        if !overflow { return product }
        return (self < 0) == (other < 0) ? .max : .min
    }

    /// `price × quantity` added to `self`: the one step every value total repeats.
    public func addingValue(_ price: Int64, times quantity: Int) -> Int64 {
        saturatingAdd(price.saturatingMultiply(Int64(quantity)))
    }
}

extension Int {
    /// `self + other`, clamped to `Int.min...Int.max`.
    public func saturatingAdd(_ other: Int) -> Int {
        let (sum, overflow) = addingReportingOverflow(other)
        if !overflow { return sum }
        return other > 0 ? .max : .min
    }
}

extension Sequence {
    /// Sum of `quantity` over the elements, clamped instead of trapping.
    public func saturatingSum(_ quantity: (Element) -> Int) -> Int {
        reduce(0) { $0.saturatingAdd(quantity($1)) }
    }
}
