#if os(macOS)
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
}
#endif
