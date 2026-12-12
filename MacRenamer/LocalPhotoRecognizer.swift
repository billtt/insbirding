import Foundation
import InsBirdingCore

/// Decode one full image at a time. Retain only metadata and candidate lists.
/// Reopening a preview after a rename doesn't require a second round of inference.
actor LocalPhotoRecognizer {
    struct Result: Sendable {
        let inventory: PhotoRenamePlan
        let reviews: [String: PhotoRecognitionReview]
    }
    private struct Cached {
        let source: PhotoRenamePlan.Row
        let photo: BirdPhoto
    }
    private var lastFolder: URL?
    private var cache: [String: Cached] = [:]
    private var names = Set<String>()

    func scan(folder: URL, progress: @escaping @MainActor @Sendable (Int, Int, String) -> Void) async throws -> Result {
        let engine = OnDeviceBioCLIP.shared
        if lastFolder != folder {
            cache.removeAll()
            lastFolder = folder
        }
        try Task.checkCancellation()
        try await engine.prepare()
        if names.isEmpty { names = await engine.knownBirdNames() }
        let inventory = try PhotoRenamePlan(folder: folder, knownNames: names)
        let todo = inventory.rows.filter { $0.status == .unmatched }
        var photos: [BirdPhoto] = []
        for (index, row) in todo.enumerated() {
            try Task.checkCancellation()
            if let hit = cache[row.id], hit.source.sameFile(as: row) {
                photos.append(hit.photo)
                continue
            }
            await progress(index, todo.count, row.original)
            var photo = BirdPhoto(filename: row.original, localFile: row.original)
            do {
                let data = try inventory.readPhoto(row)
                photo.result = try await engine.recognize(data: data, filename: row.original)
                cache[row.id] = Cached(source: row, photo: photo)
            } catch {
                photo.error = error.localizedDescription
            }
            photos.append(photo)
        }
        try Task.checkCancellation()
        return Result(inventory: inventory, reviews: PhotoRecognitionReview.evaluate(photos))
    }
}
