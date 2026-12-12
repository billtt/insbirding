import Foundation

/// A crop is identified by its original photo and geometry, independent of detector ordering.
public struct BirdTarget: Hashable, Codable, Sendable {
    public let photoID: UUID
    public let box: BirdBox
    public init(photoID: UUID, box: BirdBox) {
        self.photoID = photoID
        self.box = box
    }
}

public struct BirdQuality: Codable, Sendable {
    public let width: Int
    public let height: Int
    public let sharpness: Double?

    public init(width: Int, height: Int, sharpness: Double?) {
        self.width = width
        self.height = height
        self.sharpness = sharpness
    }

    /// Use the original pixel area. A clear crop can beat a larger, blurred crop.
    public var score: Double {
        let area = Double(width) * Double(height)
        guard let sharpness else { return area }
        return area * (0.25 + 1.5 * min(1, max(0, sharpness)))
    }
}

public struct RankedBird: Identifiable, Sendable {
    public let id: BirdTarget
    public let item: BirdShareItem
    public let quality: BirdQuality
    public let reviewReason: BirdReviewReason?
}

public struct SummaryChoice: Codable, Equatable, Sendable {
    public let target: BirdTarget
    // Previously rejected higher-scoring shots should never trigger a new-photo badge.
    public let reviewedPhotos: Set<UUID>
}

public struct SpeciesSummary: Identifiable, Sendable {
    public let id: String
    public let ranked: [RankedBird]
    public let best: RankedBird
    public let estimate: ObservationEstimate

    public func selected(_ choice: SummaryChoice?) -> RankedBird {
        guard let choice else { return best }
        return ranked.first { $0.id == choice.target } ?? best
    }

    public func choice(for target: BirdTarget) -> SummaryChoice? {
        guard ranked.contains(where: { $0.id == target }) else { return nil }
        return SummaryChoice(target: target, reviewedPhotos: Set(ranked.map(\.id.photoID)))
    }

    public func betterPhotos(than choice: SummaryChoice?) -> Set<UUID> {
        guard let choice, let current = ranked.first(where: { $0.id == choice.target }) else { return [] }
        return Set(ranked.lazy.filter {
            $0.quality.score > current.quality.score && !choice.reviewedPhotos.contains($0.id.photoID)
        }.map(\.id.photoID))
    }

    /// Apply the visible group to a copy of the records. Reject stale snapshots
    /// instead of guessing which bird a changed detector ID refers to.
    public func correcting(to name: Candidate, on date: String?, in batches: [BirdBatch]) -> [BirdBatch]? {
        var corrected = batches
        let targets = Dictionary(grouping: ranked, by: \.item.batchID)
        var matched = 0
        for i in corrected.indices {
            guard let entries = targets[corrected[i].id] else { continue }
            let keys = Set(entries.map(\.id))
            guard keys.count == entries.count,
                  corrected[i].correctNames(keys, from: id, to: name, on: date) else { return nil }
            matched += keys.count
        }
        return matched == ranked.count ? corrected : nil
    }

    func validChoice(_ choice: SummaryChoice?) -> SummaryChoice? {
        guard let choice, ranked.contains(where: { $0.id == choice.target }) else { return nil }
        return choice
    }
}

public struct DaySummary: Sendable {
    public let groups: [SpeciesSummary]
    public let pending: [SpeciesSummary]

    public func choicesAfterRenaming(_ group: SpeciesSummary, to name: Candidate,
                                    choices: [String: SummaryChoice]) -> [String: SummaryChoice] {
        let key = name.id.lowercased()
        guard key != group.id else { return choices }
        let destination = groups.first { $0.id == key }
        var updated = choices
        let sourcePick = group.validChoice(updated.removeValue(forKey: group.id))
        let destinationPick = destination?.validChoice(choices[key])
        updated[key] = nil
        if let keep = destinationPick ?? sourcePick {
            // Merging existing pictures should not produce a new-photo badge.
            let joining = destinationPick != nil ? group.ranked : destination?.ranked ?? []
            updated[key] = SummaryChoice(target: keep.target,
                                         reviewedPhotos: keep.reviewedPhotos.union(joining.map(\.id.photoID)))
        }
        return updated
    }

    public init(batches: [BirdBatch], date: String?, qualities: [BirdTarget: BirdQuality],
                choices: [String: SummaryChoice] = [:]) {
        var accepted: [String: [RankedBird]] = [:], uncertain: [String: [RankedBird]] = [:]
        var order: [String] = []
        for batch in batches {
            let photos = batch.ordered.filter { $0.captureDay == date }
            for entry in batch.assessments(photos: photos, qualities: qualities) {
                guard let quality = qualities[entry.target], quality.width > 0, quality.height > 0 else { continue }
                let key = entry.speciesKey
                if accepted[key] == nil && uncertain[key] == nil { order.append(key) }
                let ranked = RankedBird(id: entry.target, item: entry.item, quality: quality, reviewReason: entry.reason)
                // Preserve an existing daily pick only for its original species and exact crop.
                if entry.reason == nil || choices[key]?.target == entry.target {
                    accepted[key, default: []].append(ranked)
                } else {
                    uncertain[key, default: []].append(ranked)
                }
            }
        }
        groups = order.compactMap { Self.group(id: $0, entries: accepted[$0]) }
        pending = order.filter { accepted[$0] == nil }.compactMap { Self.group(id: $0, entries: uncertain[$0]) }
    }

    private static func group(id: String, entries: [RankedBird]?) -> SpeciesSummary? {
        guard let ranked = entries?.sorted(by: {
            if $0.quality.score != $1.quality.score { return $0.quality.score > $1.quality.score }
            return $0.item.photo.sortKey < $1.item.photo.sortKey
        }), let first = ranked.first else { return nil }
        return SpeciesSummary(id: id, ranked: ranked, best: first, estimate: ObservationEstimate(ranked))
    }
}
