import XCTest
@testable import InsBirdingCore

final class BirdSharingTests: XCTestCase {
    private func batch(name: String = "Species A", score: Double = 0.9, day: String? = "2000-01-02") -> BirdBatch {
        var photo = BirdPhoto(filename: "DEMO.JPG", localFile: UUID().uuidString + ".jpg")
        var metadata = PhotoMetadata.read(Data(), filename: photo.filename)
        metadata.capturedAt = day.map { $0 + "T10:00:00" }
        let bird = RecognizedBird(id: "bird-1", box: BirdBox(x: 0.2, y: 0.3, width: 0.4, height: 0.5), candidates: [Candidate(name, score: score)])
        photo.result = Recognition(sha256: "synthetic", metadata: metadata, birds: [bird], rawDetectionCount: 1, aliases: [:], model: "synthetic", seconds: 0)
        return BirdBatch(photos: [photo])
    }
    func testSelectionRestrictsDateAndDoesNotTreatUnknownAsToday() {
        let first = batch(), second = batch(day: "2000-01-03"), unknown = batch(day: nil)
        let all = [first, second, unknown]
        XCTAssertEqual(BirdSharing.selectedBatches(all, ids: Set(all.map(\.id)), dateKey: first.dateKey).map(\.id), [first.id])
        XCTAssertTrue(BirdSharing.selectedBatches(all, ids: [], dateKey: first.dateKey).isEmpty)
        XCTAssertEqual(BirdSharing.selectedBatches(all, ids: [unknown.id], dateKey: nil).map(\.id), [unknown.id])
    }
    func testMergeUsesSpeciesIdentityAndPrefersManuallyChosenPhoto() {
        let high = batch(score: 0.99), other = batch(name: "Species B")
        var manual = batch(score: 0.7); manual.confirmedPhotoID = manual.photos[0].id
        let selected = [high, other, manual]
        XCTAssertEqual(BirdSharing.items(selected, mergeSpecies: true).map(\.batchID), [manual.id, other.id])
        XCTAssertEqual(BirdSharing.items(selected, mergeSpecies: false).count, 3)
    }
    func testJSONKeepsEverySelectedBatchAndIndependentSpeciesPhotoAndBirdChoices() throws {
        var original = batch()
        var next = batch(name: "Second Species").photos[0]
        next.result?.birds?.append(RecognizedBird(id: "bird-2", box: BirdBox(x: 0, y: 0, width: 0.2, height: 0.2), candidates: [Candidate("Third Species", score: 0.8)]))
        original.photos.append(next)
        original.confirmedPhotoID = next.id; original.confirmedPhotoBirdID = "bird-2"
        original.confirmedSpecies = Candidate("User choice", score: 0.4)
        original.confirmedSpeciesPhotoID = original.photos[0].id
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let before = try encoder.encode(original)
        let duplicate = batch()
        let configuration = BirdShareConfiguration(date: original.dateKey, title: "  \n  ", batches: [original, duplicate])
        let decoded = try JSONDecoder().decode(BirdShareConfiguration.self, from: configuration.jsonData())
        XCTAssertNil(decoded.title); XCTAssertEqual(decoded.date, "2000-01-02")
        XCTAssertEqual(decoded.batches.count, 2); XCTAssertEqual(decoded.selections.count, 2)
        XCTAssertEqual(decoded.selections[0].representativePhotoID, next.id)
        XCTAssertEqual(decoded.selections[0].species?.scientificName, "User choice")
        XCTAssertEqual(decoded.selections[0].birdID, "bird-2")
        XCTAssertEqual(decoded.selections[0].box?.width, 0.2)
        XCTAssertEqual(try encoder.encode(original), before)
    }
    func testMissingSpeciesNeverMergesAndLocationUsesPhotoMetadataOnly() {
        var first = batch(), second = batch()
        first.photos[0].result = nil; second.photos[0].result = nil
        XCTAssertEqual(BirdSharing.items([first, second], mergeSpecies: true).count, 2)
        XCTAssertNil(BirdSharing.coordinate([first, second]))
        var metadata = PhotoMetadata.read(Data(), filename: "DEMO.JPG")
        metadata.latitude = 25; metadata.longitude = 121
        second.photos[0].captureMetadata = metadata
        XCTAssertEqual(BirdSharing.coordinate([first, second])?.latitude, 25)
        second.photos[0].captureMetadata?.latitude = .nan
        XCTAssertNil(BirdSharing.coordinate([second]))
    }
}
