import XCTest
import UIKit
import ImageIO
import InsBirdingCore
@testable import InsBirding

final class BirdShareRendererTests: XCTestCase {
    private func fixture() throws -> (URL, [BirdBatch]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80), format: format).image { context in
            UIColor.systemTeal.setFill(); context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }
        try XCTUnwrap(image.jpegData(compressionQuality: 0.9)).write(to: folder.appendingPathComponent("demo.jpg"))
        let batches = (0..<3).map { index -> BirdBatch in
            var photo = BirdPhoto(filename: "DEMO.JPG", localFile: "demo.jpg")
            var metadata = PhotoMetadata.read(Data(), filename: photo.filename)
            metadata.capturedAt = "2000-01-02T10:00:00"; metadata.latitude = 25; metadata.longitude = 121
            var name = Candidate("Species \(index)", score: 0.9); name.chineseName = "演示鸟种\(index)"; name.englishName = "Demo bird"
            photo.result = Recognition(sha256: "synthetic", metadata: metadata, birds: [RecognizedBird(id: "bird-1", box: BirdBox(x: 0.2, y: 0.2, width: 0.6, height: 0.6), candidates: [name])], rawDetectionCount: 1, aliases: [:], model: "demo", seconds: 0)
            return BirdBatch(photos: [photo])
        }
        return (folder, batches)
    }
    func testBothLayoutsProduceExpectedDimensionsWithoutSourceGPS() async throws {
        let (folder, batches) = try fixture()
        for layout in [BirdShareRenderer.Layout.list, .grid] {
            let destination = folder.appendingPathComponent(layout.rawValue + ".jpg")
            _ = try await BirdShareRenderer.shared.render(items: BirdSharing.items(batches, mergeSpecies: true), folder: folder, title: "演示公园", date: "2000-01-02", layout: layout, destination: destination)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(destination as CFURL, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
            XCTAssertEqual(properties[kCGImagePropertyPixelWidth as String] as? Int, 1080)
            XCTAssertEqual(properties[kCGImagePropertyPixelHeight as String] as? Int, layout == .list ? 1028 : 1608)
            XCTAssertNil(properties[kCGImagePropertyGPSDictionary as String])
            let attachment = XCTAttachment(image: try XCTUnwrap(UIImage(contentsOfFile: destination.path)))
            attachment.name = "share-render-" + layout.rawValue; attachment.lifetime = .keepAlways; add(attachment)
        }
    }
    func testBlankTitleRemovesTitleSpaceAndMissingPhotoFails() async throws {
        let (folder, batches) = try fixture()
        let output = folder.appendingPathComponent("blank.jpg")
        _ = try await BirdShareRenderer.shared.render(items: BirdSharing.items(batches, mergeSpecies: false), folder: folder, title: "   ", date: "2000-01-02", layout: .list, destination: output)
        XCTAssertEqual(UIImage(contentsOfFile: output.path)?.size.height, 928)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("demo.jpg"))
        do {
            _ = try await BirdShareRenderer.shared.render(items: BirdSharing.items(batches, mergeSpecies: false), folder: folder, title: "", date: nil, layout: .grid, destination: folder.appendingPathComponent("missing.jpg"))
            XCTFail("Missing representative photo must not silently disappear from the long image")
        } catch { XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("missing.jpg").path)) }
    }
    func testVeryLongImagesAreBoundedAndEmptySelectionRejected() throws {
        XCTAssertThrowsError(try BirdShareRenderer.Geometry(count: 0, title: nil, layout: .list))
        let large = try BirdShareRenderer.Geometry(count: 100, title: "test", layout: .grid)
        XCTAssertLessThanOrEqual(large.width * large.height * large.scale * large.scale, 32_000_001)
        XCTAssertLessThanOrEqual(large.height * large.scale, 24001)
        XCTAssertThrowsError(try BirdShareRenderer.Geometry(count: 1000, title: nil, layout: .grid))
    }
}
