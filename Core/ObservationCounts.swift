import Foundation

/// Count the largest flock in each period, treating separate periods as different birds.
public struct ObservationEstimate: Sendable {
    public struct Period: Sendable, Identifiable {
        public var id: TimeInterval { start }
        public let start: TimeInterval
        public let end: TimeInterval
        public let peak: Int
        public var timeRange: String {
            func clock(_ seconds: TimeInterval) -> String { String(format: "%02d:%02d", Int(seconds) / 3600, Int(seconds) / 60 % 60) }
            let from = clock(start), to = clock(end)
            return from == to ? from : from + " – " + to
        }
    }

    public static let gapMinutes = 5
    public let simultaneous: Int
    public let periods: [Period]
    public let missingTimes: Int
    public var total: Int {
        // With no camera times there is no basis for splitting sightings.
        periods.isEmpty ? simultaneous : periods.reduce(0) { $0 + $1.peak }
    }

    init(_ entries: [RankedBird]) {
        var maximum = 0, missing = 0
        var batches: [UUID: Period] = [:]
        let frames = Dictionary(grouping: entries, by: \.id.photoID)
        for shots in frames.values {
            guard let first = shots.first else { continue }
            let count = Set(shots.map(\.id.box)).count
            maximum = max(maximum, count)
            let photo = first.item.photo
            guard let time = Self.captureSeconds(photo.result?.capturedAt ?? photo.captureMetadata?.capturedAt) else {
                missing += 1
                continue
            }
            let id = first.item.batchID
            let old = batches[id]
            batches[id] = Period(start: min(old?.start ?? time, time), end: max(old?.end ?? time, time),
                                 peak: max(old?.peak ?? 0, count))
        }
        var visits: [Period] = []
        for batch in batches.values.sorted(by: { $0.start < $1.start }) {
            if let previous = visits.last, batch.start <= previous.end + TimeInterval(Self.gapMinutes * 60) {
                visits[visits.count - 1] = Period(start: previous.start, end: max(previous.end, batch.end),
                                                 peak: max(previous.peak, batch.peak))
            } else {
                visits.append(batch)
            }
        }
        simultaneous = maximum
        periods = visits
        missingTimes = missing
    }

    // Camera wall time only. Never infer an encounter from receipt / transfer time.
    private static func captureSeconds(_ timestamp: String?) -> TimeInterval? {
        guard let timestamp, CaptureDay.key(from: timestamp) != nil else { return nil }
        let clock = timestamp.dropFirst(10).prefix(9)
        guard clock.first == "T", clock.count == 9 else { return nil }
        let parts = clock.dropFirst().split(separator: ":")
        guard parts.count == 3, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isNumber) }),
              let hour = Int(parts[0]), hour < 24, let minute = Int(parts[1]), minute < 60,
              let second = Int(parts[2]), second < 60 else { return nil }
        let seconds = hour * 3600 + minute * 60 + second
        let suffix = timestamp.dropFirst(19)
        guard suffix.first == "." else { return TimeInterval(seconds) }
        let fraction = suffix.dropFirst().prefix(while: \.isNumber)
        return TimeInterval("\(seconds).\(fraction)")
    }
}

/// The original daily file was a plain dictionary of hand-picked photos.
public struct DailySelections: Codable, Sendable, Equatable {
    public var choices: [String: SummaryChoice]
    public var counts: [String: Int]

    public init(choices: [String: SummaryChoice] = [:], counts: [String: Int] = [:]) {
        self.choices = choices
        self.counts = counts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let legacy = try? container.decode([String: SummaryChoice].self) {
            self.init(choices: legacy)
        } else {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(choices: values.decode([String: SummaryChoice].self, forKey: .choices),
                          counts: values.decode([String: Int].self, forKey: .counts))
        }
    }

    public func count(for group: SpeciesSummary) -> Int {
        counts[group.id] ?? group.estimate.total
    }

    public func renaming(_ group: SpeciesSummary, to name: Candidate, in summary: DaySummary) -> Self {
        var next = self
        next.choices = summary.choicesAfterRenaming(group, to: name, choices: choices)
        let key = name.id.lowercased()
        guard key != group.id else { return next }
        if let original = next.counts.removeValue(forKey: group.id) {
            // Two manually entered totals may include the very same birds.
            next.counts[key] = max(original, next.counts[key] ?? 0)
        }
        return next
    }
}

/// Minimal clipboard payload for the browser extension, independent of the full photo export.
public struct ChecklistDraft: Encodable, Sendable {
    public struct Entry: Encodable, Sendable {
        public let name: String
        public let scientific: String
        public let english: String
        public let code: String?
        public let count: Int
        public let estimated: Bool

        public init(group: SpeciesSummary, selections: DailySelections) {
            let candidate = group.best.item.species
            name = group.best.item.name
            scientific = candidate?.scientificName ?? ""
            english = candidate?.englishName ?? ""
            code = candidate?.ebirdCode
            count = selections.count(for: group)
            estimated = selections.counts[group.id] == nil
        }

        public func quickEntry(withCount: Bool) -> String {
            withCount ? "\(count) \(name)" : name
        }
    }

    public let format = "InsBirding/eBird-1"
    public let date: String
    public let entries: [Entry]
    public init(date: String, groups: [SpeciesSummary], selections: DailySelections) {
        self.date = date
        entries = groups.map { Entry(group: $0, selections: selections) }
    }

    public func text() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}
