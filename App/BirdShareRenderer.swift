import UIKit
import ImageIO
import UniformTypeIdentifiers
import InsBirdingCore

// Serial, bounded image decoding, independent of the UI and the recognition queue.
actor BirdShareRenderer {
    static let shared = BirdShareRenderer()
    enum Layout: String, Sendable { case list, grid
        var title: String { self == .list ? "列表长图" : "双列长图" }
    }
    struct Geometry {
        let width: CGFloat = 1080
        let height: CGFloat
        let scale: CGFloat
        let headerHeight: CGFloat
        init(count: Int, title: String?, layout: Layout) throws {
            guard count > 0 else { throw PhotoLibraryAccess.failure("请先选择需要分享的批次。") }
            headerHeight = title == nil ? 140 : 240
            height = headerHeight + CGFloat(layout == .list ? count : (count + 1) / 2) * (layout == .list ? 236 : 644) + 80
            scale = min(1, 24000 / height, sqrt(32_000_000 / (1080 * height)))
            guard scale >= 0.5 else { throw PhotoLibraryAccess.failure("长图内容太多，请减少所选批次后分次分享。") }
        }
    }
    func render(items: [BirdShareItem], folder: URL, title: String, date: String?, layout: Layout, destination: URL) throws -> URL {
        try Task.checkCancellation()
        let heading = BirdSharing.normalizedTitle(title)
        let geometry = try Geometry(count: items.count, title: heading, layout: layout)
        let format = UIGraphicsImageRendererFormat(); format.scale = geometry.scale; format.opaque = true; format.preferredRange = .standard
        var renderError: Error?
        let image = UIGraphicsImageRenderer(size: CGSize(width: geometry.width, height: geometry.height), format: format).image { context in
            UIColor(red: 0.965, green: 0.978, blue: 0.965, alpha: 1).setFill(); context.fill(CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height))
            if let heading { Self.text(heading, in: CGRect(x: 48, y: 40, width: 984, height: 116), size: 48, weight: .bold, lines: 2) }
            Self.text(date ?? "拍摄日期未记录", in: CGRect(x: 48, y: heading == nil ? 42 : 164, width: 984, height: 44), size: 30, color: .darkGray)
            for (index, item) in items.enumerated() {
                do {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        let url = folder.appendingPathComponent(item.photo.localFile).standardizedFileURL
                        guard url.deletingLastPathComponent() == folder.standardizedFileURL else { throw PhotoLibraryAccess.failure("照片路径无效。") }
                        let thumbnail = try Self.thumbnail(url: url, box: item.box, maxPixels: layout == .list ? 440 : 900)
                        let x: CGFloat = layout == .list ? 40 : 40 + CGFloat(index % 2) * 512
                        let y = geometry.headerHeight + CGFloat(layout == .list ? index : index / 2) * (layout == .list ? 236 : 644)
                        let card = CGRect(x: x, y: y, width: layout == .list ? 1000 : 488, height: layout == .list ? 212 : 620)
                        UIColor.white.setFill(); UIBezierPath(roundedRect: card, cornerRadius: 24).fill()
                        let photoRect = layout == .list ? CGRect(x: x + 16, y: y + 16, width: 240, height: 180) : CGRect(x: x + 16, y: y + 16, width: 456, height: 456)
                        Self.draw(thumbnail, fitting: photoRect, context: context.cgContext)
                        let labelX = layout == .list ? x + 280 : x + 24
                        let labelY = layout == .list ? y + 22 : y + 488
                        let labelWidth: CGFloat = layout == .list ? 692 : 440
                        Self.text(item.name, in: CGRect(x: labelX, y: labelY, width: labelWidth, height: 100), size: layout == .list ? 42 : 36, weight: .semibold, lines: 2)
                        if let species = item.species {
                            Self.text(species.englishName, in: CGRect(x: labelX, y: layout == .list ? y + 128 : y + 578, width: labelWidth, height: 30), size: 22, color: .darkGray)
                            if layout == .list { Self.text(species.scientificName, in: CGRect(x: labelX, y: y + 164, width: labelWidth, height: 28), size: 21, color: .gray) }
                        }
                    }
                } catch { renderError = error; break }
            }
            Self.text("InsBirding  ·  github.com/billtt/insbirding", in: CGRect(x: 48, y: geometry.height - 50, width: 984, height: 28), size: 22, color: .gray)
        }
        if let renderError { throw renderError }
        try Task.checkCancellation()
        guard let pixels = image.cgImage,
              let output = CGImageDestinationCreateWithURL(destination as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw PhotoLibraryAccess.failure("无法生成分享长图。") }
        // Rendered images contain no source EXIF or GPS metadata.
        CGImageDestinationAddImage(output, pixels, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw PhotoLibraryAccess.failure("保存分享长图失败。") }
        return destination
    }
    private static func thumbnail(url: URL, box: BirdBox?, maxPixels: Int) throws -> UIImage {
        let fraction = box.map { max(0.02, max($0.width, $0.height)) } ?? 1
        guard fraction.isFinite, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              var pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: min(4096, Int(ceil(Double(maxPixels) / fraction))), kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { throw PhotoLibraryAccess.failure("无法读取照片：\(url.lastPathComponent)") }
        if let box {
            guard [box.x, box.y, box.width, box.height].allSatisfy(\.isFinite), box.width > 0, box.height > 0 else { throw PhotoLibraryAccess.failure("鸟图裁剪区域无效。") }
            let rect = CGRect(x: box.x * Double(pixels.width), y: box.y * Double(pixels.height), width: box.width * Double(pixels.width), height: box.height * Double(pixels.height)).integral.intersection(CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
            guard !rect.isNull, !rect.isEmpty, let crop = pixels.cropping(to: rect) else { throw PhotoLibraryAccess.failure("鸟图裁剪区域无效。") }
            pixels = crop
        }
        return UIImage(cgImage: pixels)
    }
    private static func draw(_ image: UIImage, fitting rect: CGRect, context: CGContext) {
        context.saveGState(); defer { context.restoreGState() }
        UIBezierPath(roundedRect: rect, cornerRadius: 14).addClip()
        UIColor(white: 0.96, alpha: 1).setFill(); context.fill(rect)
        let scale = min(rect.width / image.size.width, rect.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
    }
    private static func text(_ value: String, in rect: CGRect, size: CGFloat, weight: UIFont.Weight = .regular, color: UIColor = .black, lines: Int = 1) {
        let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        let area = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(rect.height, ceil(font.lineHeight) * CGFloat(lines)))
        (value as NSString).draw(with: area, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style], context: nil)
    }
}
