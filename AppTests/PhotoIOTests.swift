import XCTest
import UIKit
import ImageIO
import UniformTypeIdentifiers
import InsBirdingCore
@testable import InsBirding

final class PhotoIOTests:XCTestCase {
    private func fixture(type:UTType = .jpeg,orientation:Int=1)throws->URL {
        let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
        let image=UIGraphicsImageRenderer(size:CGSize(width:120,height:80),format:format).image { context in
            UIColor.red.setFill();context.fill(CGRect(x:0,y:0,width:60,height:80))
            UIColor.blue.setFill();context.fill(CGRect(x:60,y:0,width:60,height:80))
        }.cgImage!
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(type.preferredFilenameExtension ?? "jpg")
        let destination=try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL,type.identifier as CFString,1,nil))
        let properties:[String:Any]=[kCGImagePropertyOrientation as String:orientation,
          kCGImagePropertyExifDictionary as String:[kCGImagePropertyExifDateTimeOriginal as String:"2026:12:11 12:34:56",kCGImagePropertyExifSubsecTimeOriginal as String:"123",kCGImagePropertyExifOffsetTimeOriginal as String:"+08:00"],
          kCGImagePropertyGPSDictionary as String:[kCGImagePropertyGPSLatitude as String:25.5,kCGImagePropertyGPSLatitudeRef as String:"N",kCGImagePropertyGPSLongitude as String:121.25,kCGImagePropertyGPSLongitudeRef as String:"E"]]
        CGImageDestinationAddImage(destination,image,properties as CFDictionary);XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
    func testJPEGImportKeepsOriginalBytesAndCaptureMetadata() async throws {
        let url=try fixture();defer { try? FileManager.default.removeItem(at:url) }
        let before=try Data(contentsOf:url)
        let result=try await PhotoImportPreparation.shared.normalize(ImportedPhoto(url:url,filename:"DSC01234.JPG"))
        XCTAssertEqual(result.url,url);XCTAssertEqual(try Data(contentsOf:result.url),before)
        let metadata=PhotoMetadata.read(before,filename:result.filename)
        XCTAssertEqual(metadata.capturedAt,"2026-12-11T12:34:56.123");XCTAssertEqual(metadata.latitude,25.5)
    }
    func testHEICImportKeepsTimeGPSAndNormalizesOrientation() async throws {
        let source=try fixture(type:.heic,orientation:6);defer { try? FileManager.default.removeItem(at:source) }
        let result=try await PhotoImportPreparation.shared.normalize(ImportedPhoto(url:source,filename:"IMG_0001.HEIC"))
        defer { try? FileManager.default.removeItem(at:result.url) }
        XCTAssertEqual(result.filename,"IMG_0001.jpg")
        let metadata=PhotoMetadata.read(try Data(contentsOf:result.url),filename:result.filename)
        XCTAssertEqual(metadata.capturedAt,"2026-12-11T12:34:56.123");XCTAssertEqual(metadata.captureTimeZone,"+08:00")
        XCTAssertEqual(metadata.latitude,25.5);XCTAssertEqual(metadata.longitude,121.25)
        let sourceImage=try XCTUnwrap(CGImageSourceCreateWithURL(result.url as CFURL,nil))
        let image=try XCTUnwrap(CGImageSourceCreateImageAtIndex(sourceImage,0,nil))
        XCTAssertEqual(image.width,80);XCTAssertEqual(image.height,120)
    }
    func testExportUsesOrientedOriginalPixelsAndClampsAtEdge() async throws {
        let url=try fixture(orientation:6);defer { try? FileManager.default.removeItem(at:url) }
        let data=try await BirdCropExport.shared.jpeg(url:url,box:BirdBox(x:0.5,y:0,width:0.6,height:1))
        let source=try XCTUnwrap(CGImageSourceCreateWithData(data as CFData,nil))
        let image=try XCTUnwrap(CGImageSourceCreateImageAtIndex(source,0,nil))
        XCTAssertEqual(image.width,40);XCTAssertEqual(image.height,120)
        let properties=try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any])
        XCTAssertEqual((properties[kCGImagePropertyOrientation as String] as? Int) ?? 1,1)
    }

    func testSummaryUsesOrientedOriginalSizeAndClipsToImage() throws {
        let url = try fixture(orientation: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        let target = BirdTarget(photoID: UUID(), box: BirdBox(x: 0.5, y: 0, width: 0.6, height: 1))
        let tiny = BirdTarget(photoID: target.photoID, box: BirdBox(x: 0.75, y: 0, width: 0.3, height: 1))
        let measured = SummaryScoring.measure(url: url, targets: [target, tiny])
        let score = try XCTUnwrap(measured[target])
        XCTAssertEqual(score.width, 40)
        XCTAssertEqual(score.height, 120)
        // Rotating the red/blue fixture turns its vertical edge into a horizontal one.
        XCTAssertNotNil(score.sharpness)
        let small = try XCTUnwrap(measured[tiny])
        XCTAssertNil(small.sharpness)
        XCTAssertEqual(small.score, 2400)
    }

    func testFocusPrefersSharpCenterAndIgnoresBusyBorder() throws {
        func focus(blur: Bool, flat: Bool = false) throws -> Double? {
            var pixels = [UInt8](repeating: 0, count: 200 * 200)
            for y in 0..<200 {
                for x in 0..<200 {
                    let border = x < 30 || x > 170 || y < 30 || y > 170
                    let stripe = (x + y / 4) % 24
                    let soft = 25 + min(stripe, 24 - stripe) * 17
                    let hard = stripe < 12 ? 25 : 229
                    pixels[y * 200 + x] = UInt8(border ? hard : (flat ? 128 : (blur ? soft : hard)))
                }
            }
            return try pixels.withUnsafeMutableBytes { data in
                let context = try XCTUnwrap(CGContext(data: data.baseAddress, width: 200, height: 200,
                    bitsPerComponent: 8, bytesPerRow: 200, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue))
                return SummaryScoring.sharpness(image: try XCTUnwrap(context.makeImage()),
                    rect: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }
        XCTAssertNil(try focus(blur: false, flat: true))
        let sharp = try XCTUnwrap(focus(blur: false)), soft = try XCTUnwrap(focus(blur: true))
        XCTAssertGreaterThan(sharp, soft + 0.5)
    }
}
