import Foundation

public struct BirdShareItem: Identifiable, Sendable {
    public var id: UUID { batchID }
    public let batchID: UUID
    public let photo: BirdPhoto
    public let species: Candidate?
    public let birdID: String?
    public let box: BirdBox?
    public let manuallySelectedPhoto: Bool
    public var name: String { species?.chineseName ?? "未识别鸟种" }
}

public enum BirdSharing {
    public static func selectedBatches(_ batches: [BirdBatch], ids: Set<UUID>, dateKey: String?) -> [BirdBatch] {
        batches.filter { ids.contains($0.id) && $0.dateKey == dateKey && !$0.photos.isEmpty }
    }
    public static func items(_ batches: [BirdBatch], mergeSpecies: Bool) -> [BirdShareItem] {
        let all = batches.compactMap { batch -> BirdShareItem? in
            guard let photo = batch.representative else { return nil }
            let bird = batch.preferredBird(for: photo)
            return BirdShareItem(batchID: batch.id, photo: photo, species: batch.species,
                                 birdID: bird?.id, box: bird?.box, manuallySelectedPhoto: batch.confirmedPhotoID == photo.id)
        }
        guard mergeSpecies else { return all }
        var result: [BirdShareItem] = [], positions: [String: Int] = [:]
        for item in all {
            // Unidentified batches are kept separate; they are not one species.
            guard let key = item.species?.scientificName, !key.isEmpty else { result.append(item); continue }
            if let index = positions[key] {
                let old = result[index]
                if (item.manuallySelectedPhoto && !old.manuallySelectedPhoto) ||
                    (item.manuallySelectedPhoto == old.manuallySelectedPhoto && (item.species?.score ?? 0) > (old.species?.score ?? 0)) {
                    result[index] = item
                }
            } else { positions[key] = result.count; result.append(item) }
        }
        return result
    }
    public static func normalizedTitle(_ title: String) -> String? {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
    public static func coordinate(_ batches: [BirdBatch]) -> ShareCoordinate? {
        for batch in batches {
            let photos = [batch.representative].compactMap { $0 } + batch.ordered
            for photo in photos {
                if let lat = photo.result?.latitude ?? photo.captureMetadata?.latitude,
                   let lon = photo.result?.longitude ?? photo.captureMetadata?.longitude,
                   lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) {
                    return ShareCoordinate(latitude: lat, longitude: lon)
                }
            }
        }
        return nil
    }
}

public struct ShareCoordinate: Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double
}

/// An explicit summary for RAW processing, plus the complete selected records for lossless follow-up.
public struct BirdShareConfiguration: Codable, Sendable {
    public let schemaVersion: Int
    public let date: String?
    public let title: String?
    public let selections: [Selection]
    public let batches: [BirdBatch]
    public struct Selection: Codable, Sendable {
        public let batchID: UUID
        public let species: Candidate?
        public let representativePhotoID: UUID
        public let filename: String
        public let rawStemHint: String
        public let birdID: String?
        public let box: BirdBox?
        public let capturedAt: String?
        public let captureTimeZone: String?
        public let latitude: Double?
        public let longitude: Double?
    }
    public init(date: String?, title: String, batches: [BirdBatch], summaryItems: [BirdShareItem]? = nil) {
        schemaVersion = summaryItems == nil ? 1 : 2
        self.date = date; self.title = BirdSharing.normalizedTitle(title); self.batches = batches
        selections = (summaryItems ?? BirdSharing.items(batches, mergeSpecies: false)).map { item in
            let photo = item.photo
            return Selection(batchID: item.batchID, species: item.species, representativePhotoID: photo.id,
                             filename: photo.filename, rawStemHint: photo.rawStemHint, birdID: item.birdID, box: item.box,
                             capturedAt: photo.result?.capturedAt ?? photo.captureMetadata?.capturedAt,
                             captureTimeZone: photo.result?.captureTimeZone ?? photo.captureMetadata?.captureTimeZone,
                             latitude: photo.result?.latitude ?? photo.captureMetadata?.latitude,
                             longitude: photo.result?.longitude ?? photo.captureMetadata?.longitude)
        }
    }
    public func jsonData() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
