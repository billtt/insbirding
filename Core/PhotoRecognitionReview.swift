#if os(macOS)
import CoreGraphics
import Foundation

public enum BirdFilename {
    /// Use the same prefix rules for phone records, proposed names and edits.
    public static func prefix(_ text: String) -> String? {
        var parts: [String] = []
        for part in text.replacingOccurrences(of: "＋", with: "+").split(separator: "+", omittingEmptySubsequences: false) {
            let name = part.filter { !$0.isWhitespace }
            guard !name.isEmpty, name != "暂无可靠中文名", !name.hasPrefix("."),
                  name.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/:\\"))) == nil
            else { return nil }
            if !parts.contains(name) { parts.append(name) }
        }
        return parts.joined(separator: "+")
    }

    public static func alreadyNamed(_ filename: String, knownNames: Set<String>) -> Bool {
        let stem = (filename as NSString).deletingPathExtension
        guard let split = stem.firstIndex(of: "_"), split != stem.startIndex else { return false }
        let prefix = stem[..<split]
        // Custom Chinese names may be absent from the catalog. Protect them too.
        return prefix.split(separator: "+", omittingEmptySubsequences: false).allSatisfy {
            knownNames.contains($0.filter { !$0.isWhitespace }.lowercased()) ||
                $0.range(of: #"\p{Han}"#, options: .regularExpression) != nil
        }
    }
}

/// Apply the phone's evidence rules to the actual frames in each burst.
/// Missing burst metadata must never turn the whole folder into one burst.
public struct PhotoRecognitionReview: Sendable {
    public let birds: [RecognizedBird]
    public let accepted: [String]
    public let reasons: [BirdBox: BirdReviewReason]
    public let error: String?
    public var prefix: String? { BirdFilename.prefix(accepted.joined(separator: "+")) }
    public var best: Candidate? { birds.lazy.flatMap(\.candidates).max { $0.score < $1.score } }

    /// Bird boxes are already padded, in the upright photo's coordinate system.
    /// Expand around all birds together and slide the crop inside the image at edges.
    public func thumbnailCrop(in size: CGSize, aspectRatio: CGFloat) -> CGRect? {
        guard size.width > 0, size.height > 0, aspectRatio > 0 else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        var subject = CGRect.null
        for bird in birds {
            let box = bird.box
            guard box.width > 0, box.height > 0 else { continue }
            let rect = CGRect(x: box.x * size.width, y: box.y * size.height,
                              width: box.width * size.width, height: box.height * size.height)
                .intersection(bounds)
            if !rect.isEmpty { subject = subject.union(rect) }
        }
        guard !subject.isEmpty else { return nil }
        let width = min(size.width, max(subject.width, subject.height * aspectRatio))
        let height = min(size.height, max(subject.height, subject.width / aspectRatio))
        let x = min(max(0, subject.midX - width / 2), size.width - width)
        let y = min(max(0, subject.midY - height / 2), size.height - height)
        return CGRect(x: x, y: y, width: width, height: height).integral.intersection(bounds)
    }

    public static func evaluate(_ photos: [BirdPhoto]) -> [String: PhotoRecognitionReview] {
        let groups = Dictionary(grouping: photos) { $0.result?.burstKey ?? $0.id.uuidString }
        var output: [String: PhotoRecognitionReview] = [:]
        for group in groups.values {
            let batch = BirdBatch(photos: group)
            let assessments = batch.assessments(photos: batch.ordered, qualities: [:])
            let byPhoto = Dictionary(grouping: assessments, by: \.target.photoID)
            for photo in group {
                let birds = photo.result?.detectedBirds ?? []
                var names: [String] = [], reasons: [BirdBox: BirdReviewReason] = [:]
                for item in byPhoto[photo.id] ?? [] {
                    if let reason = item.reason { reasons[item.target.box] = reason }
                    else if let name = BirdFilename.prefix(item.item.name), !names.contains(name) {
                        names.append(name)
                    }
                }
                for bird in birds where bird.candidates.isEmpty { reasons[bird.box] = .small }
                output[photo.filename] = Self(birds: birds, accepted: names, reasons: reasons, error: photo.error)
            }
        }
        return output
    }
}
#endif
