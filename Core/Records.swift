import Foundation

public struct Candidate: Codable, Hashable, Sendable, Identifiable {
    public var scientificName: String
    public var chineseName: String
    public var englishName: String
    public var score: Double
    public var ebirdCode: String?
    public var id: String { scientificName }
    public init(_ name: String, score: Double) {
        scientificName = name; chineseName = name; englishName = name; self.score = score
    }
}
public struct BirdBox: Codable, Hashable, Sendable {
    // Normalized coordinates in the EXIF-oriented image, top-left origin; includes padding.
    public var x: Double; public var y: Double; public var width: Double; public var height: Double
    public init(x:Double,y:Double,width:Double,height:Double) { self.x=x;self.y=y;self.width=width;self.height=height }
}
public struct RecognizedBird: Codable, Identifiable, Sendable {
    public var id: String
    public var box: BirdBox
    public var candidates: [Candidate]
    public var detectionScore: Double?
    public init(id:String,box:BirdBox,candidates:[Candidate],detectionScore:Double?=nil) { self.id=id;self.box=box;self.candidates=candidates;self.detectionScore=detectionScore }
}
public enum BirdHitTest {
    public static func selectedID(x: Double, y: Double, birds: [RecognizedBird], currentID: String?) -> String? {
        let hits = birds.filter {
            x >= $0.box.x && x <= $0.box.x + $0.box.width && y >= $0.box.y && y <= $0.box.y + $0.box.height
        }.sorted { $0.box.width * $0.box.height < $1.box.width * $1.box.height }
        guard !hits.isEmpty else { return nil }
        // Repeated taps cycle overlapping boxes; the smaller bird is selected first.
        if hits.count > 1, let index = hits.firstIndex(where: { $0.id == currentID }) { return hits[(index + 1) % hits.count].id }
        return hits.first?.id
    }
}
public struct Recognition: Codable, Sendable {
    public var sha256: String
    public var capturedAt: String?
    public var captureTimeZone: String?
    public var latitude: Double?
    public var longitude: Double?
    public var locationSource: String?
    public var burstKey: String?
    public var sequenceNumber: Int?
    public var groupingEvidence: String
    public var box: BirdBox?
    public var candidates: [Candidate]
    public var detectionCount: Int
    public var model: String
    public var seconds: Double
    public var birds: [RecognizedBird]?
    public var rawDetectionCount: Int?
    public var detectionRevision: Int?
    public var birdAliases: [String: String]?
    public var detectedBirds: [RecognizedBird] {
        if let birds { return birds }
        // Existing records remain readable while old multi-bird results are upgraded.
        guard let box else { return [] }
        return [RecognizedBird(id:"bird-1",box:box,candidates:candidates)]
    }
}
public struct BirdPhoto: Codable, Identifiable, Sendable {
    public var id: UUID
    public var filename: String
    public var localFile: String
    public var receivedAt: Date
    public var result: Recognition?
    public var error: String?
    public var contentHash: String?
    public var captureMetadata:PhotoMetadata?
    public init(filename: String, localFile: String) {
        id = UUID(); self.filename = filename; self.localFile = localFile; receivedAt = Date()
    }
    public var sortKey: String { (result?.capturedAt ?? captureMetadata?.capturedAt ?? "9999") + "|" + filename }
    public var rawStemHint: String {
        let stem=URL(fileURLWithPath:filename).deletingPathExtension().lastPathComponent
        // Only strip Sony's retry suffix when Sony burst metadata identifies the camera file.
        guard result?.burstKey != nil, let suffix=stem.range(of:"_[0-9]+$",options:.regularExpression) else { return stem }
        return String(stem[..<suffix.lowerBound])
    }
}
public struct BirdBatch: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var photos: [BirdPhoto] = []
    public var burstKey: String?
    public var groupingConfirmed = false
    public var confirmedSpecies: Candidate?
    public var confirmedSpeciesPhotoID: UUID?
    public var confirmedPhotoID: UUID?
    public var confirmedPhotoBirdID: String?
    public var confirmedSpeciesBirdID: String?
    public init(photos: [BirdPhoto], burstKey: String? = nil) { self.photos = photos; self.burstKey = burstKey }
    public var ordered: [BirdPhoto] { photos.sorted { $0.sortKey == $1.sortKey ? $0.id.uuidString < $1.id.uuidString : $0.sortKey < $1.sortKey } }
    public var automaticPhoto: BirdPhoto? {
        let valid = ordered.filter { !($0.result?.candidates.isEmpty ?? true) }
        // Strictly greater than 80%, in capture order, never transfer-completion order.
        return valid.first { ($0.result?.candidates.first?.score ?? 0) > 0.8 }
            ?? valid.reduce(nil as BirdPhoto?) { best, photo in
                guard let best else { return photo }
                return (photo.result?.candidates.first?.score ?? -1) > (best.result?.candidates.first?.score ?? -1) ? photo : best
            }
            ?? ordered.first
    }
    public var representative: BirdPhoto? { ordered.first { $0.id == confirmedPhotoID } ?? automaticPhoto }
    public var species: Candidate? { confirmedSpecies ?? automaticPhoto?.result?.candidates.first }
    public var displayTitle: String {
        if let species { return species.chineseName }
        if photos.contains(where: { $0.result == nil && $0.error == nil }) { return "等待识别" }
        if photos.contains(where: { $0.error != nil }) { return "识别失败，待重试" }
        return "未检测到鸟"
    }
    public func preferredBird(for photo: BirdPhoto) -> RecognizedBird? {
        let birds = photo.result?.detectedBirds ?? []
        let id = confirmedPhotoID == photo.id ? confirmedPhotoBirdID : nil
        let speciesID = confirmedSpeciesPhotoID == photo.id ? confirmedSpeciesBirdID : nil
        return birds.first { $0.id == (id ?? speciesID) } ?? birds.first
    }
    public func speciesApplies(to photo: BirdPhoto, birdID: String?) -> Bool {
        guard (photo.result?.detectedBirds.count ?? 0) > 1 else { return true }
        return confirmedSpeciesPhotoID == photo.id && (confirmedSpeciesBirdID ?? "bird-1") == birdID
    }
    public func orderedCandidates(for photo: BirdPhoto, birdID: String? = nil) -> [Candidate] {
        let bird = photo.result?.detectedBirds.first { $0.id == birdID }
        var ranked = (bird?.candidates ?? photo.result?.candidates ?? []).sorted {
            $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score
        }
        // Keep the model's score order. An earlier decision with no current score goes last.
        if let confirmedSpecies, speciesApplies(to:photo,birdID:birdID ?? "bird-1"),
           !ranked.contains(where:{$0.id == confirmedSpecies.id}) { ranked.append(confirmedSpecies) }
        return ranked
    }
    public func selectedCandidate(for photo:BirdPhoto,birdID:String?=nil)->Candidate? {
        let ranked=orderedCandidates(for:photo,birdID:birdID)
        if let confirmedSpecies,speciesApplies(to:photo,birdID:birdID ?? "bird-1") {
            return ranked.first { $0.id == confirmedSpecies.id }
        }
        return ranked.first
    }
    public func displayCandidates(for photo:BirdPhoto,birdID:String?=nil) -> [Candidate] {
        let raw=photo.result?.detectedBirds.first(where:{$0.id==birdID})?.candidates ?? photo.result?.candidates ?? []
        let ranked=orderedCandidates(for:photo,birdID:birdID)
        var total=0.0,visibleIDs=Set<String>()
        for candidate in ranked {
            guard let score=raw.first(where:{$0.id==candidate.id})?.score else { continue }
            visibleIDs.insert(candidate.id)
            if score.isFinite { total += max(0,min(1,score)) }
            if total >= 0.95-1e-12 { break }
        }
        // Always retain the selected name so returning to a batch can reveal it,
        // even when a newer photo's 95% cutoff would otherwise hide that decision.
        if let confirmedSpecies,speciesApplies(to:photo,birdID:birdID ?? "bird-1") { visibleIDs.insert(confirmedSpecies.id) }
        return ranked.filter { visibleIDs.contains($0.id) }
    }
    public var needsGroupingReview: Bool { !groupingConfirmed }
    public mutating func remapBirdReferences(photoID: UUID, aliases: [String: String]) {
        func remapped(_ id: String?) -> String? {
            var target=id ?? "bird-1"
            var seen=Set<String>()
            while let next=aliases[target],seen.insert(target).inserted { target=next }
            return target == (id ?? "bird-1") ? id : target
        }
        if confirmedPhotoID == photoID { confirmedPhotoBirdID=remapped(confirmedPhotoBirdID) }
        if confirmedSpeciesPhotoID == photoID { confirmedSpeciesBirdID=remapped(confirmedSpeciesBirdID) }
    }
}
public enum RecordExport {
    public static func csv(_ batches: [BirdBatch]) -> String {
        var rows = [["batch_id", "species_zh", "scientific_name", "ebird_code", "species_confirmed", "photo_confirmed", "grouping_confirmed", "representative_filename", "raw_stem_hint", "capture_time", "capture_timezone", "latitude", "longitude", "location_source", "relative_score", "species_evidence_filename", "photo_count", "model", "representative_bird_id", "species_evidence_bird_id", "detected_bird_count"]]
        for b in batches {
            let p = b.representative; let r = p?.result; let s = b.species
            rows.append([b.id.uuidString, s?.chineseName ?? "", s?.scientificName ?? "", s?.ebirdCode ?? "", String(b.confirmedSpecies != nil), String(b.confirmedPhotoID != nil), String(!b.needsGroupingReview), p?.filename ?? "", p?.rawStemHint ?? "", r?.capturedAt ?? "", r?.captureTimeZone ?? "", r?.latitude.map(String.init(describing:)) ?? "", r?.longitude.map(String.init(describing:)) ?? "", r?.locationSource ?? "", s.map { String($0.score) } ?? "", batches.flatMap(\.photos).first { $0.id == b.confirmedSpeciesPhotoID }?.filename ?? (b.confirmedSpecies == nil ? b.automaticPhoto?.filename ?? "" : ""), String(b.photos.count), r?.model ?? "", b.confirmedPhotoBirdID ?? (p.flatMap { b.preferredBird(for:$0)?.id } ?? ""), b.confirmedSpeciesBirdID ?? "", String(r?.detectionCount ?? 0)])
        }
        func quote(_ value: String) -> String {
            // Protect spreadsheet consumers from formula execution; JSON keeps exact original names.
            let formulaLike = ["=", "+", "-", "@", "\t", "\r"].contains(where: { value.hasPrefix($0) }) && Double(value) == nil
            let safe = formulaLike ? "'" + value : value
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return "\u{FEFF}" + rows.map { $0.map(quote).joined(separator: ",") }.joined(separator: "\r\n")
    }
}

public extension Recognition {
    init(sha256:String,metadata:PhotoMetadata,birds:[RecognizedBird],rawDetectionCount:Int,aliases:[String:String],model:String,seconds:Double) {
        self.sha256=sha256;capturedAt=metadata.capturedAt;captureTimeZone=metadata.captureTimeZone
        latitude=metadata.latitude;longitude=metadata.longitude;locationSource=metadata.latitude == nil ? nil : "photo_exif"
        burstKey=metadata.burstKey;sequenceNumber=metadata.sequenceNumber;groupingEvidence=metadata.groupingEvidence
        self.birds=birds;box=birds.first?.box;candidates=birds.first?.candidates ?? [];detectionCount=birds.count
        self.rawDetectionCount=rawDetectionCount;birdAliases=aliases;detectionRevision=3;self.model=model;self.seconds=seconds
    }
}
