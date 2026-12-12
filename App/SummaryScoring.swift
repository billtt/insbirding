import Foundation
import CoreGraphics
import ImageIO
import InsBirdingCore

/// Serial ImageIO work keeps a day's worth of camera JPEGs out of memory.
actor SummaryScoring {
    #if os(iOS)
    static let shared = SummaryScoring()

    struct Result: Sendable {
        let summary: DaySummary
        let qualities: [BirdTarget: BirdQuality]
        let unavailable: Int
    }

    func rank(session: BirdShareSession, choices: [String: SummaryChoice],
              progress: @Sendable (Int, Int) async -> Void) async throws -> Result {
        let (quality, missing) = try await measurements(session: session, titlesOnly: false, progress: progress)
        let summary = DaySummary(batches: session.batches, date: session.date, qualities: quality, choices: choices)
        return Result(summary: summary, qualities: quality, unavailable: missing)
    }

    // For old records without embedded measurements, opening the main screen only
    // needs the cache and image headers. Never decode an entire day on startup.
    func titleQualities(session: BirdShareSession) async throws -> [BirdTarget: BirdQuality] {
        try await measurements(session: session, titlesOnly: true, progress: { _, _ in }).0
    }

    private func measurements(session: BirdShareSession, titlesOnly: Bool,
                              progress: @Sendable (Int, Int) async -> Void) async throws -> ([BirdTarget: BirdQuality], Int) {
        let photos = session.batches.flatMap(\.photos).filter {
            $0.captureDay == session.date && !($0.result?.detectedBirds.isEmpty ?? true)
        }
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("bird-quality-v1-" + session.dayID + ".json")
        var quality = (try? JSONDecoder().decode([BirdTarget: BirdQuality].self, from: Data(contentsOf: cache))) ?? [:]
        var embedded = [BirdTarget: BirdQuality]()
        var missing = 0, changed = false
        // Keep completed measurements even if the user closes a long first scan early.
        defer {
            if changed && !titlesOnly { try? JSONEncoder().encode(quality).write(to: cache, options: .atomic) }
        }
        for (index, photo) in photos.enumerated() {
            try Task.checkCancellation()
            if !titlesOnly && index % 10 == 0 { await progress(index, photos.count) }
            let targets = (photo.result?.detectedBirds ?? []).filter { $0.quality == nil }.map {
                BirdTarget(photoID: photo.id, box: $0.box)
            }
            if titlesOnly && targets.allSatisfy({ quality[$0] != nil }) { continue }
            let file = session.folder.appendingPathComponent(photo.localFile).standardizedFileURL
            guard file.deletingLastPathComponent() == session.folder.standardizedFileURL,
                  FileManager.default.fileExists(atPath: file.path) else {
                for target in targets { quality[target] = nil }
                missing += 1
                continue
            }
            for bird in photo.result?.detectedBirds ?? [] {
                if let known = bird.quality {
                    embedded[BirdTarget(photoID: photo.id, box: bird.box)] = known
                }
            }
            guard targets.contains(where: { quality[$0] == nil }) else { continue }
            let measured = autoreleasepool { Self.measure(url: file, targets: targets, titlesOnly: titlesOnly) }
            if measured.isEmpty { missing += 1 }
            quality.merge(measured) { old, new in titlesOnly ? old : new }
            changed = true
        }
        try Task.checkCancellation()
        return (quality.merging(embedded) { _, new in new }, missing)
    }

    #endif
    static func originalSize(_ source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let rotated = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return CGSize(width: rotated ? height : width, height: rotated ? width : height)
    }

    static func measure(url: URL, targets: [BirdTarget], titlesOnly: Bool = false) -> [BirdTarget: BirdQuality] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let original = originalSize(source) else { return [:] }
        let preview = titlesOnly ? nil : CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 2560
        ] as CFDictionary)
        var result: [BirdTarget: BirdQuality] = [:]
        for target in targets {
            result[target] = measure(box: target.box, original: original, preview: preview)
        }
        return result
    }

    static func measure(box: BirdBox, original: CGSize, preview: CGImage?) -> BirdQuality? {
        guard [box.x, box.y, box.width, box.height].allSatisfy(\.isFinite), box.width > 0, box.height > 0 else { return nil }
        let rect = CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !rect.isEmpty else { return nil }
        let w = Int((rect.width * original.width).rounded()), h = Int((rect.height * original.height).rounded())
        let focus = preview.flatMap { sharpness(image: $0, rect: rect) }
        return BirdQuality(width: w, height: h, sharpness: focus)
    }

    /// Estimate edge sharpness in the central 64% of the box to reduce influence from branches and sky.
    static func sharpness(image: CGImage, rect: CGRect) -> Double? {
        let center = rect.insetBy(dx: rect.width * 0.18, dy: rect.height * 0.18)
        let region = center.applying(CGAffineTransform(scaleX: CGFloat(image.width), y: CGFloat(image.height))).integral
        guard let crop = image.cropping(to: region), min(crop.width, crop.height) >= 24 else { return nil }
        let scale = min(1, 256.0 / Double(max(crop.width, crop.height)))
        let w = Int(Double(crop.width) * scale), h = Int(Double(crop.height) * scale)
        guard min(w, h) >= 12 else { return nil }
        var gray = [UInt8](repeating: 0, count: w * h)
        let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }

        // Compare energy at 1 and 3 pixels across the same edges. Average across the
        // other axis and ignore weak transitions so sensor noise has less influence.
        var fine = 0, coarse = 0, edges = 0
        for y in 1..<(h - 2) {
            for x in 1..<(w - 2) {
                let p = y * w + x
                for axis in 0...1 {
                    let step = axis == 0 ? 1 : w, across = axis == 0 ? w : 1
                    let far = Int(gray[p + 2 * step]) + Int(gray[p + 2 * step + across])
                        - Int(gray[p - step]) - Int(gray[p - step + across])
                    guard abs(far) >= 36 else { continue }
                    let near = Int(gray[p + step]) + Int(gray[p + step + across]) - Int(gray[p]) - Int(gray[p + across])
                    fine += min(near * near, far * far)
                    coarse += far * far
                    edges += 1
                }
            }
        }
        guard edges >= max(12, w * h / 500) else { return nil }
        let ratio = Double(fine) / Double(coarse)
        return max(0, min(1, (ratio - 0.12) / 0.21))
    }
}
