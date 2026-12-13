// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import ImageIO
import SwiftUI
import XCTest

@testable import Foilark

/// The exported PNG: exactly 1080 × 1920 px for every image, the same whatever the phone's theme, written to the cache
/// and handed to the share sheet (android `ShareImages.kt` / `ImageShare.kt`).
@MainActor
final class ShareImageRenderTests: XCTestCase {
    private func pixelSize(of png: Data) throws -> (width: Int, height: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try XCTUnwrap(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try XCTUnwrap(properties[kCGImagePropertyPixelHeight] as? Int)
        return (width, height)
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("share-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testTheShareSizeIs360By640At3xWhichIs1080By1920() {
        XCTAssertEqual(ShareImageSize.width * ShareImageSize.density, CGFloat(ShareImageSize.pixelWidth))
        XCTAssertEqual(ShareImageSize.height * ShareImageSize.density, CGFloat(ShareImageSize.pixelHeight))
        XCTAssertEqual(ShareImageSize.pixelWidth * 16, ShareImageSize.pixelHeight * 9, "9:16")
    }

    func testEveryImageExportsAsExactly1080By1920() throws {
        for variant in ShareFixtures.variants {
            let png = try ShareImageRenderer.png(of: SetShareImage(data: variant.data, tab: variant.tab))
            let size = try pixelSize(of: png)
            XCTAssertEqual(size.width, 1080, variant.name)
            XCTAssertEqual(size.height, 1920, variant.name)
            XCTAssertGreaterThan(png.count, 10_000, "\(variant.name): the image is not blank")
        }
    }

    func testTheImageIsTheSameInADarkPhone() throws {
        // Always Pearl light, whatever the phone's theme and text size (`ShareCanvas`).
        let data = ShareFixtures.partial
        let light = try ShareImageRenderer.png(of: SetShareImage(data: data, tab: .map).environment(\.colorScheme, .light))
        let dark = try ShareImageRenderer.png(
            of: SetShareImage(data: data, tab: .map)
                .environment(\.colorScheme, .dark)
                .environment(\.dynamicTypeSize, .accessibility3)
        )
        XCTAssertEqual(light, dark)
    }

    // MARK: Files

    func testThePngIsWrittenAsTheNamedFileAndOlderOnesGo() throws {
        let base = try temporaryDirectory()
        let first = try ImageShare.write(Data([1, 2, 3]), name: "foilark-slots-151", in: base)
        XCTAssertEqual(first.lastPathComponent, "foilark-slots-151.png")
        XCTAssertEqual(first.deletingLastPathComponent().lastPathComponent, "shares")
        XCTAssertEqual(try Data(contentsOf: first), Data([1, 2, 3]))

        let second = try ImageShare.write(Data([4]), name: "foilark-missing-151", in: base)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path), "the folder holds at most the image being shared")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: second.deletingLastPathComponent().path), ["foilark-missing-151.png"])
    }

    // MARK: Model

    func testSharingRendersTheCurrentTabAndOpensTheShareSheet() throws {
        let base = try temporaryDirectory()
        var rendered: [SetShareTab] = []
        let model = SetShareModel(data: ShareFixtures.missingFew, directory: base) { _, tab in
            rendered.append(tab)
            return Data([9])
        }
        model.select(.missing)
        model.shareImage()

        XCTAssertEqual(rendered, [.missing])
        XCTAssertFalse(model.failed)
        XCTAssertFalse(model.sharing)
        let items = try XCTUnwrap(model.items)
        let file = try XCTUnwrap(items.items.first as? URL)
        XCTAssertEqual(file.lastPathComponent, SetShare.fileName(ShareFixtures.missingFew, tab: .missing) + ".png")
    }

    func testAFailedRenderIsSaidInsteadOfNothingHappening() throws {
        struct Boom: Error {}
        let model = SetShareModel(data: ShareFixtures.partial, directory: try temporaryDirectory()) { _, _ in throw Boom() }
        model.shareImage()
        XCTAssertTrue(model.failed)
        XCTAssertFalse(model.sharing)
        XCTAssertNil(model.items)
    }

    func testTheTextChecklistIsSharedAsText() throws {
        let model = SetShareModel(data: ShareFixtures.missingFew)
        model.select(.missing)
        model.shareText()
        let text = try XCTUnwrap(model.items?.items.first as? String)
        XCTAssertEqual(text, SetShareLabels.checklistText(ShareFixtures.missingFew))
        XCTAssertTrue(model.showsTextAction)
        // Only the missing list offers it, and only when something is missing.
        model.select(.map)
        XCTAssertFalse(model.showsTextAction)
        model.select(.missing)
        XCTAssertFalse(SetShareModel(data: ShareFixtures.missingComplete).showsTextAction)
    }

    func testANewTabStartsWithTheNumbersClosed() {
        let model = SetShareModel(data: ShareFixtures.partial)
        model.numbersShown = true
        model.select(.map)
        XCTAssertTrue(model.numbersShown, "the same tab keeps them")
        model.select(.missing)
        XCTAssertFalse(model.numbersShown)
        XCTAssertEqual(model.tab, .missing)
    }

    func testTheCaptionFollowsHowManyNumbersTheImageFits() {
        let model = SetShareModel(data: ShareFixtures.missingMany)
        model.select(.missing)
        XCTAssertEqual(model.caption, .mapNoArt)
        model.reportFitted(88)
        XCTAssertEqual(model.caption, .cutNote(88))
    }

    func testTheMissingListTellsHowManyNumbersFit() async throws {
        let counts = Counts()
        let image = MissingListImage(data: ShareFixtures.missingMany) { counts.add($0) }
        _ = try ShareImageRenderer.png(of: image)
        try await Task.sleep(nanoseconds: 300_000_000)
        let fitted = try XCTUnwrap(counts.last, "the layout reports what it fits")
        XCTAssertGreaterThan(fitted, 0)
        XCTAssertLessThan(fitted, ShareFixtures.missingMany.missingLines.count, "a long list is cut with a '+ N more' line")
    }

    // MARK: Preview

    func testThePreviewIsAsWideAsTheRoomAllowsAndNeverBiggerThanTheImage() {
        // Phone: the page is 353 wide, there is room for 560 high → the width wins.
        XCTAssertEqual(ShareImagePreview<EmptyView>.shownWidth(availableWidth: 353, maxHeight: 900), 353)
        // iPad: never bigger than the image itself.
        XCTAssertEqual(ShareImagePreview<EmptyView>.shownWidth(availableWidth: 700, maxHeight: 900), 360)
        // Little room: the height decides, in the image's 9:16.
        XCTAssertEqual(ShareImagePreview<EmptyView>.shownWidth(availableWidth: 353, maxHeight: 320), 180)
    }
}

@MainActor
private final class Counts {
    private(set) var last: Int?
    func add(_ count: Int) { last = count }
}
