#if os(macOS)
import Foundation

/// A frame can contain several species. Separate frames with the same camera
/// number, however, must agree before we can name a Lightroom export.
public struct PhotoNameCatalog: Sendable {
    public let date: String?
    public private(set) var photoCount = 0
    public private(set) var species = Set<String>()

    enum Match: Equatable {
        case named(String, virtualCopy: Bool)
        case ambiguous, unmatched, alreadyNamed
    }

    private var originals: [String: Set<String>] = [:]
    private var rawHints: [String: Set<String>] = [:]

    public enum ImportError: LocalizedError {
        case checklist, unreadable, empty
        public var errorDescription: String? {
            switch self {
            case .checklist: "eBird 补录文件没有照片文件名。请在当日汇总中点「导出」，选择「JSON 记录」。"
            case .unreadable: "无法读取这份记录。请使用 InsBirding 导出的「JSON 记录」或原始 records.json。"
            case .empty: "记录中没有可用的鸟名和文件名。请核对鸟种后重新导出。"
            }
        }
    }

    public init(data: Data) throws {
        let decoder = JSONDecoder()
        let batches: [BirdBatch]
        let selected: Set<String>?
        let picks: [UUID: [BirdShareConfiguration.Selection]]
        if let export = try? decoder.decode(BirdShareConfiguration.self, from: data),
           (1...2).contains(export.schemaVersion) {
            date = export.date
            batches = export.batches
            // Version 1 exported batches. Version 2 exports selected species on a single day.
            selected = export.schemaVersion == 2 ? Set(export.selections.compactMap { $0.species?.id.lowercased() }) : nil
            picks = Dictionary(grouping: export.selections, by: \.representativePhotoID)
        } else if let records = try? decoder.decode([BirdBatch].self, from: data) {
            date = nil
            batches = records
            selected = nil
            picks = [:]
        } else {
            struct Header: Decodable { let format: String }
            if let header = try? decoder.decode(Header.self, from: data), header.format.hasPrefix("InsBirding/eBird") {
                throw ImportError.checklist
            }
            throw ImportError.unreadable
        }

        for batch in batches {
            let photos = batch.photos.filter { selected == nil || $0.captureDay == date }
            let entries = Dictionary(grouping: batch.assessments(photos: photos, qualities: [:]), by: \.target.photoID)
            for photo in photos {
                let chosen = picks[photo.id] ?? []
                var names: [String] = []
                func include(_ candidate: Candidate?) {
                    guard let candidate, selected?.contains(candidate.id.lowercased()) != false else { return }
                    let name = candidate.chineseName.filter { !$0.isWhitespace }
                    guard !name.isEmpty, !name.hasPrefix("."),
                          name.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/:\\"))) == nil,
                          !names.contains(name) else { return }
                    names.append(name)
                }
                for entry in entries[photo.id] ?? [] {
                    // A selected crop may have been explicitly kept despite weak evidence.
                    if let pick = chosen.first(where: { $0.box == entry.target.box && $0.species != nil }) {
                        include(pick.species)
                    } else if entry.reason == nil {
                        include(batch.confirmedName(for: photo, birdID: entry.item.birdID) ?? entry.item.species)
                    }
                }
                if photo.id == batch.confirmedSpeciesPhotoID, (photo.result?.detectedBirds ?? []).isEmpty {
                    include(batch.confirmedSpecies)
                }
                for pick in chosen { include(pick.species) }
                let stem = ((photo.filename as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
                guard !names.isEmpty, !stem.isEmpty else { continue }
                photoCount += 1
                species.formUnion(names)
                let prefix = names.joined(separator: "+")
                originals[stem, default: []].insert(prefix)
                let hint = photo.rawStemHint.lowercased()
                if hint != stem { rawHints[hint, default: []].insert(prefix) }
            }
        }
        guard photoCount > 0 else { throw ImportError.empty }
    }

    private func lookup(_ stem: String) -> (prefixes: Set<String>, copy: Bool)? {
        if let exact = originals[stem] ?? rawHints[stem] { return (exact, false) }
        guard let dash = stem.lastIndex(of: "-") else { return nil }
        let suffix = stem[stem.index(after: dash)...]
        guard suffix.first != "0", suffix.allSatisfy({ $0.isASCII && $0.isNumber }),
              let index = Int(suffix), index >= 2 else { return nil }
        let base = String(stem[..<dash])
        guard let names = originals[base] ?? rawHints[base] else { return nil }
        return (names, true)
    }

    func match(_ filename: String) -> Match {
        let stem = (filename as NSString).deletingPathExtension.lowercased()
        // Retain the exact original spelling and extension when actually renaming.
        if let hit = lookup(stem) {
            guard hit.prefixes.count == 1, let name = hit.prefixes.first else { return .ambiguous }
            return .named(name, virtualCopy: hit.copy)
        }
        for split in stem.indices where stem[split] == "_" {
            let base = String(stem[stem.index(after: split)...])
            if let hit = lookup(base), hit.prefixes.contains(where: { $0.lowercased() == stem[..<split] }) {
                return .alreadyNamed
            }
        }
        return .unmatched
    }
}
#endif
