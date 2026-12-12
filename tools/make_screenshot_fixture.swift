// Synthetic illustrations and records for documentation screenshots; never recognition evidence.
import AppKit
import ImageIO
import UniformTypeIdentifiers
import Foundation

@main struct ScreenshotFixture {
    static func main() throws {
        let multi = CommandLine.arguments.last == "--multi"
        guard CommandLine.arguments.count == (multi ? 3 : 2) else { fatalError("Provide a dedicated output directory") }
        let root = URL(fileURLWithPath: CommandLine.arguments[1]), fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("Photos"), withIntermediateDirectories: true)
        let names = [("大山雀", "Great Tit", "Parus major"), ("白鹡鸰", "White Wagtail", "Motacilla alba"), ("白头鹎", "Light-vented Bulbul", "Pycnonotus sinensis")]
        var batches: [BirdBatch] = []
        for (index, item) in names.enumerated() {
            let image = draw(index: index, multi: multi && index == 2)
            var photos: [BirdPhoto] = []
            for frame in 1...[7,11,5][index] {
                let file = "DEMO_\(index+1)_\(frame).jpg"
                let url = root.appendingPathComponent("Photos/" + file)
                let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
                precondition(CGImageDestinationFinalize(destination))
                var photo = BirdPhoto(filename: file, localFile: file)
                var primary = Candidate(item.2, score: 0.92)
                primary.chineseName = item.0; primary.englishName = item.1
                var alternative = Candidate("Pycnonotus jocosus", score: 0.06)
                alternative.chineseName = "红耳鹎"; alternative.englishName = "Red-whiskered Bulbul"
                let bird = RecognizedBird(id: "bird-1", box: BirdBox(x: 0.48, y: 0.21, width: 0.36, height: 0.48), candidates: [primary, alternative], detectionScore: 0.9)
                var metadata = PhotoMetadata.read(Data(), filename: file)
                metadata.capturedAt = String(format: "2000-01-02T09:%02d:%02d", 10+index*5, frame)
                var birds = [bird]
                if multi && index == 2 {
                    let wagtail = batches[1].photos[0].result!.candidates[0]
                    birds.append(RecognizedBird(id: "bird-2", box: BirdBox(x: 0.15, y: 0.23, width: 0.26, height: 0.38),
                                                candidates: [wagtail], detectionScore: 0.92))
                    if frame == 2 {
                        var uncertain = alternative
                        uncertain.score = 0.99
                        birds.append(RecognizedBird(id: "bird-3", box: BirdBox(x: 0.65, y: 0.73, width: 0.2, height: 0.22),
                                                    candidates: [uncertain], detectionScore: 0.30))
                    }
                }
                photo.result = Recognition(sha256: "synthetic", metadata: metadata, birds: birds, rawDetectionCount: birds.count, aliases: [:], model: "DEMO: synthetic UI fixture, not model output", seconds: 0)
                photos.append(photo)
            }
            var batch = BirdBatch(photos: photos)
            batch.confirmedPhotoID = photos[0].id; batch.confirmedPhotoBirdID = "bird-1"
            batches.append(batch)
        }
        try JSONEncoder().encode(batches).write(to: root.appendingPathComponent("records.json"), options: .atomic)
        print("Prepared synthetic illustrations and demo records; no real photographs or inference results")
    }
    static func draw(index: Int, multi: Bool) -> CGImage {
        let context = CGContext(data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 6400, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.13, green: 0.24, blue: 0.21, alpha: 1)); context.fill(CGRect(x: 0,y: 0,width: 1600,height: 1000))
        for i in 0..<15 {
            context.setFillColor(CGColor(red: 0.35, green: 0.52, blue: 0.39, alpha: 0.12))
            context.fillEllipse(in: CGRect(x: (i*397)%1600-100, y: (i*257)%1000-100, width: 180+(i%4)*70, height: 180+(i%4)*70))
        }
        context.setStrokeColor(CGColor(red: 0.48, green: 0.38, blue: 0.23, alpha: 1)); context.setLineWidth(20); context.setLineCap(.round)
        context.move(to: CGPoint(x: 170,y: 240)); context.addLine(to: CGPoint(x: 1500,y: 430)); context.strokePath()
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let color = [NSColor.systemYellow, NSColor.white, NSColor(srgbRed: 0.9,green: 0.93,blue: 0.8,alpha: 1)][index]
        let symbol = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: nil)!.withSymbolConfiguration(.init(paletteColors: [color]))!
        symbol.draw(in: CGRect(x: 800,y: 350,width: 500,height: 400))
        if multi {
            let second = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: nil)!.withSymbolConfiguration(.init(paletteColors: [.white]))!
            second.draw(in: CGRect(x: 282, y: 420, width: 330, height: 298))
        }
        ("DEMO · SYNTHETIC IMAGE" as NSString).draw(at: CGPoint(x: 48,y: 45), withAttributes: [.font:NSFont.systemFont(ofSize: 22,weight: .medium), .foregroundColor:NSColor.white.withAlphaComponent(0.65)])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }
}
