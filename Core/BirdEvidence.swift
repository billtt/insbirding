import Foundation

/// Reasons for withholding an automatic name. The original detections stay available for review.
public enum BirdReviewReason: String, Sendable {
    case small = "鸟框偏小"
    case blurry = "细节模糊"
    case detection = "鸟类检测分数低"
    case classification = "鸟种分数低"
    case isolated = "缺少同批其他照片佐证"
}

public enum BirdEvidence {
    public static let classificationMinimum = 80

    enum Level {
        case accepted
        case needsRepeat
        case review(BirdReviewReason)
    }

    static func level(detection: Double?, species: Double, quality: BirdQuality?) -> Level {
        // Older records may lack a detector score or measured dimensions. Only use known signals.
        let side = quality.map { min($0.width, $0.height) }
        if let side, side < 120 { return .review(.small) }
        if let detection, detection < 0.55 { return .review(.detection) }
        if species < 0.65 { return .review(.classification) }
        if let sharpness = quality?.sharpness, sharpness < 0.10 { return .review(.blurry) }
        if (side ?? 160) >= 160, (detection ?? 0.70) >= 0.70, species >= 0.85 { return .accepted }
        return .needsRepeat
    }
}

struct BirdAssessment {
    let target: BirdTarget
    let item: BirdShareItem
    let speciesKey: String
    let level: BirdEvidence.Level
    var reason: BirdReviewReason?
}

extension BirdBatch {
    func assessments(photos: [BirdPhoto], qualities: [BirdTarget: BirdQuality]) -> [BirdAssessment] {
        var entries: [BirdAssessment] = []
        var support: [String: Set<UUID>] = [:]
        for photo in photos {
            for bird in photo.result?.detectedBirds ?? [] {
                let manual = confirmedName(for: photo, birdID: bird.id) != nil
                guard let species = selectedCandidate(for: photo, birdID: bird.id),
                      !species.chineseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let key = species.id.lowercased()
                let target = BirdTarget(photoID: photo.id, box: bird.box)
                let quality = bird.quality ?? qualities[target]
                let level: BirdEvidence.Level = manual ? .accepted :
                    BirdEvidence.level(detection: bird.detectionScore, species: species.score, quality: quality)
                let item = BirdShareItem(batchID: id, photo: photo, species: species, birdID: bird.id,
                                         box: bird.box, manuallySelectedPhoto: confirmedPhotoID == photo.id)
                var entry = BirdAssessment(target: target, item: item, speciesKey: key, level: level)
                if case let .review(reason) = level { entry.reason = reason }
                else { support[key, default: []].insert(photo.id) }
                entries.append(entry)
            }
        }
        // Multiple boxes in the same frame cannot corroborate each other.
        for i in entries.indices {
            if case .needsRepeat = entries[i].level, (support[entries[i].speciesKey]?.count ?? 0) < 2 {
                entries[i].reason = .isolated
            }
        }
        return entries
    }

    public func displayTitle(qualities: [BirdTarget: BirdQuality]) -> String {
        var names = confirmedSpecies.map { [$0.chineseName] } ?? []
        for entry in assessments(photos: ordered, qualities: qualities) where entry.reason == nil {
            if !names.contains(entry.item.name) { names.append(entry.item.name) }
        }
        if !names.isEmpty { return names.joined(separator: "+") }
        if photos.contains(where: { $0.result == nil && $0.error == nil }) { return "等待识别" }
        if photos.contains(where: { $0.error != nil }) { return "识别失败，待重试" }
        if photos.contains(where: { $0.result?.detectedBirds.isEmpty == false }) { return "待核对" }
        return "未检测到鸟"
    }
}
