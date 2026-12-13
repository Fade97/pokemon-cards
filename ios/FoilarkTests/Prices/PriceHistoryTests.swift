// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The chart data mapping (`PriceChart`, `ChangeLine`, `PriceHistoryBlock`) and the shared `HistoryChart` refresh.
final class PriceHistoryTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let start = LocalDate(year: 2026, month: 8, day: 18)!

    private func points(_ amounts: [Int64?]) -> [PricePoint] {
        amounts.enumerated().compactMap { index, amount in
            amount.map { PricePoint(date: start.plus(days: Int64(index)), amountMinor: $0) }
        }
    }

    // MARK: Chart data

    func testFewerThanTwoDaysDrawNoChart() {
        XCTAssertNil(PriceChartData(points: [], currency: "USD"))
        XCTAssertNil(PriceChartData(points: points([100]), currency: "USD"))
        XCTAssertNotNil(PriceChartData(points: points([100, 101]), currency: "USD"))
    }

    func testDaysArePlacedByDateSoAGapIsALongerSegment() throws {
        let data = try XCTUnwrap(PriceChartData(points: points([100, nil, nil, 130, 90]), currency: "USD"))
        XCTAssertEqual(data.entries.map(\.day), [start, start.plus(days: 3), start.plus(days: 4)])
        XCTAssertEqual(data.entries[1].date.timeIntervalSince(data.entries[0].date), 3 * 86_400)
        XCTAssertEqual(data.entries.map(\.amount), [1.0, 1.3, 0.9])
        XCTAssertEqual(data.minMinor, 90)
        XCTAssertEqual(data.maxMinor, 130)
        XCTAssertEqual(data.yDomain, 0.9...1.3)
        XCTAssertEqual(data.xDomain.lowerBound, start.startOfDayUTC.date)
        XCTAssertEqual(data.xDomain.upperBound, start.plus(days: 4).startOfDayUTC.date)
    }

    func testAFlatLineSitsInTheMiddle() throws {
        let data = try XCTUnwrap(PriceChartData(points: points([250, 250, 250]), currency: "EUR"))
        let domain = data.yDomain
        XCTAssertLessThan(domain.lowerBound, 2.5)
        XCTAssertGreaterThan(domain.upperBound, 2.5)
        XCTAssertEqual((domain.lowerBound + domain.upperBound) / 2, 2.5, accuracy: 0.000_1)
    }

    func testScrubbingPicksTheNearestDay() throws {
        let data = try XCTUnwrap(PriceChartData(points: points([100, nil, nil, 130, 90]), currency: "USD"))
        let nearSecond = start.plus(days: 2).startOfDayUTC.date.addingTimeInterval(3_600 * 13)
        XCTAssertEqual(data.entry(nearest: nearSecond).day, start.plus(days: 3))
        XCTAssertEqual(data.entry(nearest: start.startOfDayUTC.date.addingTimeInterval(-86_400)).day, start)
        XCTAssertEqual(data.scrubLabel(data.entries[1], locale: en), "$1.30 · Aug 21, 2026")
    }

    func testVoiceOverHearsTheRangeEndsAndExtremes() throws {
        let data = try XCTUnwrap(PriceChartData(points: points([100, 130, 90, 112]), currency: "USD"))
        XCTAssertEqual(
            data.accessibilitySummary(locale: en),
            "Price chart from Aug 18, 2026 to Aug 21, 2026: $1.00 to $1.12, lowest $0.90, highest $1.30"
        )
    }

    func testTheChangeLineSignsTheAmountAndPercentage() {
        let up = HistoryChange(first: PricePoint(date: start, amountMinor: 100), last: PricePoint(date: start.plus(days: 9), amountMinor: 112), currency: "USD", locale: en)
        XCTAssertEqual(up.text, "+$0.12 (+12%) since Aug 18, 2026")
        XCTAssertEqual(up.direction, .up)
        let down = HistoryChange(first: PricePoint(date: start, amountMinor: 200), last: PricePoint(date: start, amountMinor: 150), currency: "EUR", locale: en)
        XCTAssertEqual(down.text, "−€0.50 (−25%) since Aug 18, 2026")
        XCTAssertEqual(down.direction, .down)
        let flat = HistoryChange(first: PricePoint(date: start, amountMinor: 0), last: PricePoint(date: start, amountMinor: 0), currency: "USD", locale: en)
        XCTAssertEqual(flat.text, "±$0.00 since Aug 18, 2026")
        XCTAssertEqual(flat.direction, .flat)
    }

    func testTheNoteSaysWhyThereIsNoChart() {
        func note(_ status: HistoryStatus) -> String {
            HistoryUiState(range: .quarter, points: [], currency: "USD", status: status).note
        }
        XCTAssertEqual(note(.loading), "Loading price history…")
        XCTAssertEqual(note(.ready), "No price history yet. It grows by one day every night.")
        XCTAssertEqual(note(.failed), "The price service is not reachable, so there is no price history to show.")
        XCTAssertEqual(note(.refused), "The price service did not accept this device for Pro.")
        XCTAssertEqual(HistoryRange.allCases.map(\.chipLabel), ["30 days", "90 days", "1 year"])
    }

    // MARK: HistoryChart

    @MainActor
    private func settle(_ chart: HistoryChart) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while chart.status == .loading && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @MainActor
    func testWithoutProNothingIsFetched() async {
        let repository = PreviewPriceHistoryRepository(today: PreviewPrices.today)
        let chart = HistoryChart(repository: repository)
        chart.update(isPro: false, cardIds: ["sv03.5-003"])
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(repository.refreshes, [])
    }

    @MainActor
    func testProFetchesTheRangeAndARangeChangeFetchesAgain() async {
        let repository = PreviewPriceHistoryRepository(today: PreviewPrices.today)
        let chart = HistoryChart(repository: repository)
        XCTAssertEqual(chart.range, .quarter)
        chart.update(isPro: true, cardIds: ["sv03.5-003"])
        await settle(chart)
        XCTAssertEqual(chart.status, .ready)
        chart.setRange(.year)
        await settle(chart)
        XCTAssertEqual(repository.refreshes, [PreviewPrices.today.minus(days: 90), PreviewPrices.today.minus(days: 365)])
        XCTAssertEqual(chart.from, PreviewPrices.today.minus(days: 365))
    }

    @MainActor
    func testARefusedTokenAndAnOfflineBackendShowAsSuch() async {
        let refused = HistoryChart(repository: PreviewPriceHistoryRepository(today: PreviewPrices.today, refreshResult: .notPro))
        refused.update(isPro: true, cardIds: ["a"])
        await settle(refused)
        XCTAssertEqual(refused.status, .refused)

        let offline = HistoryChart(repository: PreviewPriceHistoryRepository(today: PreviewPrices.today, refreshResult: .failed(reason: "offline")))
        offline.update(isPro: true, cardIds: ["a"])
        await settle(offline)
        XCTAssertEqual(offline.status, .failed)
    }

    @MainActor
    func testNoCardsIsReadyAndNoRepositoryIsOffline() {
        let empty = HistoryChart(repository: PreviewPriceHistoryRepository(today: PreviewPrices.today))
        empty.update(isPro: true, cardIds: [])
        XCTAssertEqual(empty.status, .ready)

        let none = HistoryChart(repository: nil)
        none.update(isPro: true, cardIds: ["a"])
        XCTAssertEqual(none.status, .failed)
    }
}
