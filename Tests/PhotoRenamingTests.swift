#if os(macOS)
import CoreGraphics
import XCTest
@testable import InsBirdingCore

final class PhotoRenamingTests: XCTestCase {
    private let day = "2000-01-01"
    private let manager = FileManager.default
    private var folder: URL!

    override func setUpWithError() throws {
        folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        if let folder { try manager.removeItem(at: folder) }
    }

    private func photo(_ filename: String, _ names: [String], score: Double = 0.95) -> BirdPhoto {
        var photo = BirdPhoto(filename: filename, localFile: UUID().uuidString)
        let birds = names.enumerated().map { index, name in
            RecognizedBird(id: "bird-\(index + 1)", box: BirdBox(x: Double(index) * 0.2, y: 0, width: 0.2, height: 0.2),
                           candidates: [Candidate(name, score: score)])
        }
        var metadata = PhotoMetadata.read(Data(), filename: filename)
        metadata.capturedAt = day + "T01:00:00"
        photo.result = Recognition(sha256: "synthetic", metadata: metadata, birds: birds, rawDetectionCount: birds.count,
                                   aliases: [:], model: "synthetic", seconds: 0)
        return photo
    }

    private func catalog(_ photos: [BirdPhoto]) throws -> PhotoNameCatalog {
        try PhotoNameCatalog(data: JSONEncoder().encode([BirdBatch(photos: photos)]))
    }

    private func write(_ name: String, _ contents: String = "photo") throws {
        try Data(contents.utf8).write(to: folder.appendingPathComponent(name))
    }

    private func read(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    func testThumbnailKeepsAllBirdsVisibleAndUsesUprightImageBounds() throws {
        func crop(_ boxes: [BirdBox], size: CGSize = CGSize(width: 1200, height: 800)) -> CGRect? {
            let birds = boxes.enumerated().map { RecognizedBird(id: String($0.offset), box: $0.element, candidates: []) }
            let review = PhotoRecognitionReview(birds: birds, accepted: [], reasons: [:], error: nil)
            return review.thumbnailCrop(in: size, aspectRatio: 1.5)
        }
        XCTAssertNil(crop([]))
        XCTAssertNil(crop([BirdBox(x: 1.1, y: 0, width: 0.1, height: 0.2)]))
        let right = BirdBox(x: 0.875, y: 0.25, width: 0.125, height: 0.25)
        XCTAssertEqual(crop([right]), CGRect(x: 900, y: 200, width: 300, height: 200))
        let left = BirdBox(x: 0, y: 0.75, width: 0.125, height: 0.25)
        XCTAssertEqual(crop([right, left]), CGRect(x: 0, y: 0, width: 1200, height: 800))
        let tall = BirdBox(x: 0.25, y: 0.125, width: 0.5, height: 0.75)
        XCTAssertEqual(crop([tall], size: CGSize(width: 800, height: 1200)),
                       CGRect(x: 0, y: 150, width: 800, height: 900))
    }

    func testDayExportIncludesOtherFramesAndHonorsSpeciesDayAndManualEdits() throws {
        let a = photo("001.JPG", ["白鹭"])
        let b = photo("002.JPG", ["白鹭", "白鹭", "误识别"])
        let c = photo("003.JPG", ["白鹭", "翠鸟"])
        let weak = photo("004.JPG", ["白鹭"], score: 0.1)
        var later = photo("005.JPG", ["白鹭"])
        later.result?.capturedAt = "2000-01-02T01:00:00"
        var batch = BirdBatch(photos: [a, b, c, weak, later])
        batch.confirmName(Candidate("苍鹭", score: 0), photo: b, bird: b.result?.detectedBirds.last)
        let entries = batch.assessments(photos: batch.ordered, qualities: [:])
        let selected = entries.filter { $0.item.photo.id == a.id || $0.item.name == "苍鹭" }.map(\.item)
        let export = BirdShareConfiguration(date: day, title: "", batches: [batch], summaryItems: selected)
        let names = try PhotoNameCatalog(data: export.jsonData())
        XCTAssertEqual(names.photoCount, 3)
        XCTAssertEqual(names.species, ["白鹭", "苍鹭"])
        XCTAssertEqual(names.match("002-2.jpg"), .named("白鹭+苍鹭", virtualCopy: true))
        XCTAssertEqual(names.match("003.jpg"), .named("白鹭", virtualCopy: false))
        XCTAssertEqual(names.match("004.jpg"), .unmatched)
        XCTAssertEqual(names.match("005.jpg"), .unmatched)
        let pinned = try XCTUnwrap(entries.first { $0.item.photo.id == weak.id })
        let changed = BirdShareConfiguration(date: day, title: "", batches: [batch], summaryItems: [pinned.item])
        XCTAssertEqual(try PhotoNameCatalog(data: changed.jsonData()).match("004.jpg"), .named("白鹭", virtualCopy: false))
    }

    func testOldExportAndExplicitNameWithoutDetection() throws {
        let a = photo("frame.jpg", [])
        var batch = BirdBatch(photos: [a])
        batch.confirmName(Candidate(" 白 鹭 ", score: 0), photo: a, bird: nil)
        let old = BirdShareConfiguration(date: day, title: "", batches: [batch])
        for data in [try old.jsonData(), try JSONEncoder().encode([batch])] {
            XCTAssertEqual(try PhotoNameCatalog(data: data).match("frame.jpg"), .named("白鹭", virtualCopy: false))
        }
    }

    func testExactStemBeforeCopyOrSonyHintAndAmbiguousRecords() throws {
        var sony = photo("X_1.JPG", ["白鹭"])
        sony.result?.burstKey = "burst"
        let names = try catalog([sony, photo("X-2.ARW", ["翠鸟"]), photo("test.JPG", ["白鹭"]), photo("Test.jpg", ["苍鹭"])])
        XCTAssertEqual(names.match("x-2.jpg"), .named("翠鸟", virtualCopy: false))
        XCTAssertEqual(names.match("X-3.JPG"), .named("白鹭", virtualCopy: true))
        XCTAssertEqual(names.match("x_1.jpg"), .named("白鹭", virtualCopy: false))
        XCTAssertEqual(names.match("test-2.tiff"), .ambiguous)
        for file in ["x-1.jpg", "x-0.jpg", "x-02.jpg", "x-3-2.jpg", "otherX.jpg"] {
            XCTAssertEqual(names.match(file), .unmatched)
        }
    }

    func testSelectionCopyNoDoublePrefixAndUndo() throws {
        let names = try catalog([photo("_DSC001.ARW", ["白鹭"])])
        for file in ["_dsc001.jpg", "_DSC001-2.JPG", "_DSC001-3.Tif", "other.png", "_DSC001.xmp", "_DSC001.ARW"] {
            try write(file, file)
        }
        let subfolder = folder.appendingPathComponent("_DSC001.png")
        try manager.createDirectory(at: subfolder, withIntermediateDirectories: false)
        try write("_DSC001.png/_DSC001.jpg")
        try manager.createSymbolicLink(at: folder.appendingPathComponent("_DSC001.jpeg"),
                                       withDestinationURL: folder.appendingPathComponent("_dsc001.jpg"))
        let plan = try PhotoRenamePlan(folder: folder, catalog: names)
        XCTAssertEqual(plan.rows.count, 4)
        XCTAssertEqual(plan.eligible, ["_dsc001.jpg", "_DSC001-2.JPG", "_DSC001-3.Tif"])
        let result = try plan.perform(selected: ["_dsc001.jpg", "_DSC001-2.JPG", "other.png"])
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertEqual(try read("白鹭__dsc001.jpg"), "_dsc001.jpg")
        XCTAssertEqual(try read("白鹭__DSC001-2.JPG"), "_DSC001-2.JPG")
        XCTAssertEqual(try read("_DSC001.png/_DSC001.jpg"), "photo")
        let again = try PhotoRenamePlan(folder: folder, catalog: names)
        XCTAssertEqual(again.eligible, ["_DSC001-3.Tif"])
        XCTAssertEqual(again.rows.filter { $0.status == .alreadyNamed }.count, 2)
        let restored = try result.undo.perform(selected: result.undo.eligible)
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(try read("_DSC001-2.JPG"), "_DSC001-2.JPG")
    }

    func testNoOverwriteAndNoRenamingChangedFiles() throws {
        let names = try catalog([photo("x.jpg", ["白鹭"])])
        for file in ["x.jpg", "x-2.jpg", "x-3.jpg", "x-4.jpg", "白鹭_x.JPG"] { try write(file) }
        let plan = try PhotoRenamePlan(folder: folder, catalog: names)
        XCTAssertEqual(plan.rows.first { $0.original == "x.jpg" }?.status, .occupied)
        try write("白鹭_x-2.jpg", "occupied")
        try write("x-3.jpg", "changed")
        let result = try plan.perform(selected: plan.eligible)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.failures.count, 2)
        XCTAssertEqual(try read("白鹭_x-2.jpg"), "occupied")
        XCTAssertEqual(try read("x-3.jpg"), "changed")
        try write("x-4.jpg", "new file")
        let restored = try result.undo.perform(selected: result.undo.eligible)
        XCTAssertEqual(restored.count, 0)
        XCTAssertEqual(restored.failures.count, 1)
        XCTAssertEqual(try read("x-4.jpg"), "new file")
        XCTAssertEqual(try read("白鹭_x-4.jpg"), "photo")
    }

    func testUnsafeNamesAndWrongFile() throws {
        XCTAssertThrowsError(try catalog([photo("a.jpg", ["../invalid"])]))
        XCTAssertThrowsError(try PhotoNameCatalog(data: Data(#"{"format":"InsBirding/eBird-1","entries":[]}"#.utf8))) {
            XCTAssertTrue($0.localizedDescription.contains("eBird"))
        }
        XCTAssertThrowsError(try PhotoNameCatalog(data: Data()))
    }

    func testLocalReviewUsesPhoneRulesAndOnlyCorroboratesWithinBursts() throws {
        let good = photo("good.jpg", ["白鹭","白鹭","苍鹭"])
        var tiny = photo("small.jpg", ["白鹭"])
        tiny.result?.birds?[0].quality = BirdQuality(width: 60, height: 90, sharpness: 1)
        var blurred = photo("blurred.jpg", ["白鹭"])
        blurred.result?.birds?[0].quality = BirdQuality(width: 400, height: 500, sharpness: 0.02)
        let a = photo("a.jpg", ["白鹭"], score: 0.75)
        let b = photo("b.jpg", ["白鹭"], score: 0.75)
        var c = photo("c.jpg", ["苍鹭"], score: 0.75)
        var d = photo("d.jpg", ["苍鹭"], score: 0.75)
        c.result?.burstKey = "burst"
        d.result?.burstKey = "burst"
        let result = PhotoRecognitionReview.evaluate([good,tiny,blurred,a,b,c,d])
        XCTAssertEqual(result["good.jpg"]?.prefix, "白鹭+苍鹭")
        XCTAssertEqual(result["small.jpg"]?.reasons.values.first, .small)
        XCTAssertEqual(result["blurred.jpg"]?.reasons.values.first, .blurry)
        XCTAssertNil(result["a.jpg"]?.prefix)
        XCTAssertNil(result["b.jpg"]?.prefix)
        XCTAssertEqual(result["a.jpg"]?.best?.chineseName, "白鹭")
        XCTAssertEqual(result["c.jpg"]?.prefix, "苍鹭")
        XCTAssertEqual(result["d.jpg"]?.prefix, "苍鹭")
    }

    func testMissingChineseNameIsReviewableWithoutNamingFilesAfterThePlaceholder() {
        let missing = photo("missing.jpg", ["暂无可靠中文名"])
        let mixed = photo("mixed.jpg", ["白鹭","暂无可靠中文名"])
        let reviews = PhotoRecognitionReview.evaluate([missing,mixed])
        XCTAssertNil(reviews["missing.jpg"]?.prefix)
        XCTAssertEqual(reviews["missing.jpg"]?.birds.count,1)
        XCTAssertEqual(reviews["mixed.jpg"]?.prefix,"白鹭")
        XCTAssertNil(BirdFilename.prefix("暂无可靠中文名"))
    }

    func testReviewUsesOneHighestScoringNameAndAllowsDeselectRenameAndUndo() throws {
        try write("one-2.jpg")
        try write("two.jpg")
        var uncertain = photo("one-2.jpg", ["白鹭", "苍鹭"], score: 0.3)
        uncertain.result?.birds?[1].candidates = [Candidate("苍鹭", score: 0.6), Candidate("白鹭", score: 0.2)]
        let reviews = PhotoRecognitionReview.evaluate([uncertain, photo("two.jpg", ["翠鸟"], score: 0.45)])
        let plan = try PhotoRenamePlan(folder: folder).applying(reviews: reviews, edits: [:])
        XCTAssertEqual(plan.eligible, ["one-2.jpg", "two.jpg"])
        XCTAssertTrue(plan.rows.allSatisfy { $0.status == .review })
        XCTAssertEqual(plan.rows.first { $0.id == "one-2.jpg" }?.proposed, "苍鹭_one-2.jpg")
        let result = try plan.perform(selected: plan.eligible.subtracting(["two.jpg"]))
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(try read("苍鹭_one-2.jpg"), "photo")
        XCTAssertEqual(try read("two.jpg"), "photo")
        XCTAssertEqual(try result.undo.perform(selected: result.undo.eligible).count, 1)
        XCTAssertEqual(try read("one-2.jpg"), "photo")
    }

    func testReviewSkipsUnusableNamesAndConflictsAndPreservesAcceptedSpecies() throws {
        var empty = photo("tiny.jpg", ["苍鹭"])
        empty.result?.birds?[0].candidates = []
        var mixed = photo("mixed.jpg", ["白鹭", "苍鹭"])
        mixed.result?.birds?[1].quality = BirdQuality(width: 85, height: 90, sharpness: 1)
        mixed.result?.birds?[1].candidates = [Candidate("苍鹭", score: 0.99)]
        let photos = [empty, mixed, photo("missing.jpg", ["暂无可靠中文名"], score: 0.3),
                      photo("conflict.jpg", ["白鹭"], score: 0.3)]
        for item in photos { try write(item.filename) }
        try write("白鹭_conflict.jpg")
        let plan = try PhotoRenamePlan(folder: folder).applying(reviews: PhotoRecognitionReview.evaluate(photos), edits: [:])
        XCTAssertEqual(plan.eligible, ["mixed.jpg"])
        XCTAssertEqual(plan.rows.first { $0.id == "mixed.jpg" }?.proposed, "白鹭_mixed.jpg")
        XCTAssertEqual(plan.rows.first { $0.id == "conflict.jpg" }?.status, .occupied)
        for name in ["tiny.jpg", "missing.jpg"] {
            let row = try XCTUnwrap(plan.rows.first { $0.id == name })
            XCTAssertEqual(row.status, .review)
            XCTAssertNil(row.proposed)
            XCTAssertFalse(row.canRename)
        }
    }

    func testLocalSkipsNamedPhotosAndSupportsEditingAndUndo() throws {
        for file in ["白鹭+苍鹭_DSC12.JPG","CustomBird_123.jpg","_DSC01.jpg","IMG_02-2.JPG","bad.jpg","blank.jpg"] {
            try write(file)
        }
        let base = try PhotoRenamePlan(folder: folder, knownNames: ["custombird"])
        XCTAssertEqual(Set(base.rows.filter { $0.status == .alreadyNamed }.map(\.id)),
                       ["白鹭+苍鹭_DSC12.JPG","CustomBird_123.jpg"])
        var failure = BirdPhoto(filename: "bad.jpg", localFile: "bad.jpg")
        failure.error = "synthetic"
        let reviews = PhotoRecognitionReview.evaluate([
            photo("_DSC01.jpg",["白鹭"]), photo("IMG_02-2.JPG",["苍鹭"],score:0.1), photo("blank.jpg",[]), failure
        ])
        let auto = base.applying(reviews: reviews, edits: [:])
        XCTAssertEqual(auto.eligible, ["_DSC01.jpg", "IMG_02-2.JPG"])
        XCTAssertEqual(auto.rows.first { $0.id == "IMG_02-2.JPG" }?.status, .review)
        XCTAssertEqual(auto.rows.first { $0.id == "IMG_02-2.JPG" }?.proposed, "苍鹭_IMG_02-2.JPG")
        XCTAssertEqual(auto.rows.first { $0.id == "bad.jpg" }?.status, .failed)
        XCTAssertEqual(auto.rows.first { $0.id == "blank.jpg" }?.status, .noBird)
        let manual = base.applying(reviews: reviews, edits: [
            "_DSC01.jpg":"苍 鹭 ＋ 白鹭+苍鹭", "IMG_02-2.JPG":"白鹭", "blank.jpg":"翠鸟",
            "白鹭+苍鹭_DSC12.JPG":"翠鸟", "bad.jpg":"../bad"
        ])
        XCTAssertEqual(manual.eligible, ["_DSC01.jpg","IMG_02-2.JPG","blank.jpg"])
        let result = try manual.perform(selected: manual.eligible)
        XCTAssertEqual(result.count,3)
        XCTAssertEqual(try read("苍鹭+白鹭__DSC01.jpg"),"photo")
        XCTAssertEqual(try read("白鹭_IMG_02-2.JPG"),"photo")
        XCTAssertEqual(try result.undo.perform(selected: result.undo.eligible).count,3)
        XCTAssertEqual(try read("_DSC01.jpg"),"photo")
    }

    func testPhotoPreviewCannotBeReboundToAReplacementFileByEditing() throws {
        try write("raw.jpg")
        try write("白鹭_raw.jpg")
        let base = try PhotoRenamePlan(folder: folder)
        let row = try XCTUnwrap(base.rows.first { $0.original == "raw.jpg" })
        XCTAssertEqual(try base.readPhoto(row),Data("photo".utf8))
        let occupied = base.applying(reviews: [:], edits: ["raw.jpg":"白鹭"])
        XCTAssertTrue(occupied.eligible.isEmpty)
        try write("raw.jpg","new photo")
        XCTAssertThrowsError(try base.readPhoto(row))
        let edited = base.applying(reviews: [:], edits: ["raw.jpg":"苍鹭"])
        XCTAssertEqual(try edited.perform(selected: edited.eligible).count,0)
        XCTAssertEqual(try read("raw.jpg"),"new photo")
    }
}
#endif
