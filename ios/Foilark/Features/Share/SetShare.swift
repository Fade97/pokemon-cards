// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import FoilarkCore
import Foundation

// Port of android `ui/collections/SetShare.kt` and the pure parts of `SetShareViews.kt` (#170, #250): what the set share
// images and the text checklist show, and the layout maths behind them. No card art (ADR 0009), only numbers and names.

/// One slot on the shared slot map (#170): its short number, owned or not, a secret rare, on the wishlist.
struct ShareSlot: Sendable, Hashable {
    var label: String
    var owned: Bool
    var secret: Bool
    var wanted: Bool
}

/// One line of the missing-card checklist: "003/165", the card's name when the catalog knows it, wanted or not.
struct MissingLine: Sendable, Hashable {
    var number: String
    var name: String?
    var wanted: Bool
}

/// What both share images and the text checklist of a set show (#170): no card art, only numbers and names.
struct SetShareData: Sendable, Hashable {
    var setName: String
    /// "EN" or "DE, EN" when the user narrowed the languages, else all of the set's languages; nil for none.
    var languages: String?
    var progress: SetProgress
    var missing: SetMissing
    var slots: [ShareSlot]
    var missingLines: [MissingLine]
    /// When the base set was completed (#169): the day its last base number was first owned. Nil while numbers are
    /// missing; then the slot map is a progress picture, complete it is the certificate.
    var completedOn: LocalDate?
    /// The language codes the map covers ("de", "en"): with more than one, a copy in any of them fills a square.
    var languageCodes: [String]

    init(
        setName: String, languages: String?, progress: SetProgress, missing: SetMissing, slots: [ShareSlot],
        missingLines: [MissingLine], completedOn: LocalDate? = nil, languageCodes: [String] = []
    ) {
        self.setName = setName
        self.languages = languages
        self.progress = progress
        self.missing = missing
        self.slots = slots
        self.missingLines = missingLines
        self.completedOn = completedOn
        self.languageCodes = languageCodes
    }

    /// How many languages the map covers (#250).
    var languageCount: Int { max(languageCodes.count, 1) }
    var anyWanted: Bool { missingLines.contains { $0.wanted } }
    var multilingual: Bool { languageCount > 1 }
}

/// The two images the sheet offers: the slot map (the certificate once the base set is complete) and the missing list.
enum SetShareTab: Int, Sendable, CaseIterable {
    case map, missing
}

enum SetShare {
    /// Up to this many missing cards are listed with their names on the image; more become a grid of numbers.
    static let namedLines = 18
    /// Numbers shown on the missing-list image before "+ 40 more"; the text checklist always has all of them.
    static let numberChips = 150
    /// Numbers per line of the numbers toggle: one VoiceOver stop each.
    static let numberGroup = 10
    /// The gap before the secret rares on the slot map, as a share of one cell.
    static let secretGap: Float = 0.4
    static let wantedMark = "★"

    /// The share data of `detail` as the set screen shows it now (its chosen languages), every slot in print order,
    /// secret rares included. `wantedKeys` are the `slotNumberKey`s of this set's still-wanted wishlist prints; a
    /// missing slot among them is marked, so friends see what matters most.
    static func build(
        detail: SetDetail,
        languages: String?,
        wantedKeys: Set<String>,
        zone: TimeZone = .current,
        languageCodes: [String] = []
    ) -> SetShareData {
        let total = detail.set.printedTotal
        let slots = detail.slots.map { slot -> ShareSlot in
            let key = slotNumberKey(slot.localId)
            // Padded like the set grid ("001"), so the map reads the same as the app and "151" is never mistaken for
            // the set's name (#221).
            return ShareSlot(
                label: padCollectorNumber(slot.localId, total > 0 ? total : nil),
                owned: slot.owned,
                secret: isSecret(key, total),
                wanted: !slot.owned && wantedKeys.contains(key)
            )
        }
        let missing = detail.slots.filter { !$0.owned }.map { slot in
            MissingLine(
                number: numberText(slot.localId, total),
                name: slot.card?.name,
                wanted: wantedKeys.contains(slotNumberKey(slot.localId))
            )
        }
        // Only the copies that fill the shown slots (the chosen languages), so a language-filtered map with gaps is
        // never titled a certificate because another language completed the set (#221).
        let shownUuids = Set(detail.slots.flatMap(\.copyUuids))
        let completedOn = Recaps.completionDate(
            detail.copies.filter { shownUuids.contains($0.copy.uuid) }, printedTotal: total, zone: zone
        )
        return SetShareData(
            setName: detail.set.name, languages: languages, progress: detail.progress, missing: detail.missing,
            slots: slots, missingLines: missing, completedOn: completedOn, languageCodes: languageCodes
        )
    }

    /// "003/165 Venusaur ★" per missing card, for the text checklist; wanted ones carry the star.
    static func checklistLines(_ lines: [MissingLine]) -> [String] {
        lines.map { line in
            [line.number, line.name, line.wanted ? wantedMark : nil].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// How many columns of square cells fit `count` slots into a `width` × `height` area with the largest cells:
    /// a 165-card set fills the page, a 30-card one gets big squares.
    static func gridColumns(count: Int, width: Float, height: Float, secret: Int = 0) -> Int {
        if count <= 0 || width <= 0 || height <= 0 { return 1 }
        var best = 1
        var bestSize = -Float.infinity
        // Kotlin `maxBy`: the first of equally good column counts wins.
        for columns in 1...count {
            let size = min(width / Float(columns), height / rows(count: count, columns: columns, secret: secret))
            if size > bestSize {
                bestSize = size
                best = columns
            }
        }
        return best
    }

    /// Rows of the grid: the main set, then, when the last `secret` of `count` slots are secret rares, those on rows of
    /// their own after a `secretGap` (in cells), so the map shows where the main set ends (#250).
    static func rows(count: Int, columns: Int, secret: Int = 0) -> Float {
        let main = count - secret
        let mainRows = (Float(main) / Float(columns)).rounded(.up)
        if secret <= 0 || main <= 0 { return (Float(count) / Float(columns)).rounded(.up) }
        return mainRows + secretGap + (Float(secret) / Float(columns)).rounded(.up)
    }

    /// The side of one square cell for `count` slots in `columns` columns of a `width` × `height` area: the smaller of
    /// the column width and the row height, so a tall set (141 slots in 10 × 15) never runs past the bottom.
    static func cellSize(count: Int, columns: Int, width: Float, height: Float, secret: Int = 0) -> Float {
        min(width / Float(columns), height / max(rows(count: count, columns: columns, secret: secret), 1))
    }

    // MARK: The numbers toggle (#250)

    /// Whether the numbers list shows owned numbers (else missing ones): the slot map lists the shorter non-empty list,
    /// owned on a complete set, never an empty "Missing (0)"; the missing list always lists missing ones (#250).
    static func listsOwned(_ data: SetShareData, tab: SetShareTab) -> Bool {
        if tab == .missing { return false }
        let owned = data.slots.filter(\.owned).count
        let missing = data.missingLines.count
        return missing == 0 || (owned > 0 && owned <= missing)
    }

    /// Whether the numbers toggle has any to show for this tab.
    static func hasNumbers(_ data: SetShareData, tab: SetShareTab) -> Bool {
        tab == .map ? !data.slots.isEmpty : !data.missingLines.isEmpty
    }

    /// The owned numbers of the slot map.
    static func ownedNumbers(_ data: SetShareData) -> [String] {
        data.slots.filter(\.owned).map(\.label)
    }

    /// The missing numbers of the list ("003" with the star when wanted), without the "/165".
    static func missingNumbers(_ data: SetShareData) -> [String] {
        data.missingLines.map { chipLabel($0) }
    }

    /// The still-wanted numbers of the slot map.
    static func wantedNumbers(_ data: SetShareData) -> [String] {
        data.slots.filter(\.wanted).map(\.label)
    }

    /// "003" or "003 ★": a missing line as a number chip and in the numbers list.
    static func chipLabel(_ line: MissingLine) -> String {
        let number = line.number.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? line.number
        return number + (line.wanted ? " " + wantedMark : "")
    }

    /// The file name of the exported image: `foilark-slots-151.png`.
    static func fileName(_ data: SetShareData, tab: SetShareTab) -> String {
        let letters = data.setName.filter { character in
            character.unicodeScalars.allSatisfy { scalar in
                switch scalar.properties.generalCategory {
                case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber:
                    return true
                default:
                    return false
                }
            }
        }
        return "foilark-" + (tab == .map ? "slots-" : "missing-") + letters.lowercased()
    }

    /// What the caption under the preview says (#218, #221, #250). The slot map has numbers only; the missing list has
    /// names while they fit, numbers when there are more, and when not all of them fit it says how many it shows and
    /// that the text has them all.
    enum Caption: Equatable {
        /// "German and English: a copy in any of these languages fills a square. Numbers only, no card pictures."
        case mapLanguages
        case mapNoArt
        case noArt
        case cutNote(Int)
    }

    static func caption(_ data: SetShareData, tab: SetShareTab, fitted: Int) -> Caption {
        let missing = data.missingLines.count
        let multilingualCaption = tab == .map && data.multilingual && data.languages != nil
        if multilingualCaption { return .mapLanguages }
        if tab == .map { return .mapNoArt }
        if missing <= namedLines { return .noArt }
        if fitted >= 0 && fitted < missing { return .cutNote(fitted) }
        return .mapNoArt
    }

    /// Numbers past the printed total are secret rares; letters (TG05) too, as the set header counts them.
    private static func isSecret(_ key: String, _ printedTotal: Int) -> Bool {
        guard printedTotal > 0 else { return false }
        guard let n = Int(key), n >= 1, n <= printedTotal else { return true }
        return false
    }

    private static func numberText(_ localId: String, _ printedTotal: Int) -> String {
        let number = padCollectorNumber(localId, printedTotal > 0 ? printedTotal : nil)
        return printedTotal > 0 ? number + "/" + padCollectorNumber(String(printedTotal), printedTotal) : number
    }
}

// MARK: Number chips of the missing list

/// The missing numbers as chips, as many as the image has room for, then "+ 40 more prints": measured, not a fixed
/// count, so long ids (SWSH050) never overfill the page (#250). Port of the maths in `FittedChips`.
enum MissingChips {
    /// Where each chip goes, row by row (a chip that would pass `width` starts a new row), and the bottom of the rows
    /// so far after each chip.
    static func place(sizes: [CGSize], width: CGFloat, gap: CGFloat) -> (positions: [CGPoint], bottoms: [CGFloat]) {
        var positions: [CGPoint] = []
        var bottoms: [CGFloat] = []
        positions.reserveCapacity(sizes.count)
        bottoms.reserveCapacity(sizes.count)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for size in sizes {
            if x > 0 && x + size.width > width {
                y += rowHeight + gap
                x = 0
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            x += size.width + gap
            rowHeight = max(rowHeight, size.height)
            bottoms.append(y + rowHeight)
        }
        return (positions, bottoms)
    }

    /// How many of the chips stay: all of them when they fit, else as many as leave room for the "+ N more" line.
    /// `total` is the number of missing cards (not only the chips drawn), `moreHeight` the line with its gap.
    static func shown(bottoms: [CGFloat], total: Int, maxHeight: CGFloat, moreHeight: CGFloat) -> Int {
        func fits(_ count: Int) -> Bool {
            if count == 0 { return true }
            let bottom = bottoms[count - 1]
            return count == total ? bottom <= maxHeight : bottom + moreHeight <= maxHeight
        }
        var shown = bottoms.count
        while shown > 0 && !fits(shown) { shown -= 1 }
        return shown
    }
}
