import XCTest
import InsBirdingCore
@testable import InsBirding

@MainActor final class BatchEditingTests:XCTestCase {
    private func photo(day:String?,name:String)->BirdPhoto {
        var photo=BirdPhoto(filename:name,localFile:name)
        var metadata=PhotoMetadata.read(Data(),filename:name);metadata.capturedAt=day.map { $0+"T12:00:00" }
        photo.contentHash=name;photo.result=Recognition(sha256:name,metadata:metadata,birds:[],rawDetectionCount:0,aliases:[:],model:"test",seconds:0)
        return photo
    }
    func testDateNavigationAndDeleteOnlyTheConfirmedBatch() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=BirdStore(rootURL:root)
        let first=photo(day:"2026-12-10",name:"first.jpg"),second=photo(day:"2026-12-11",name:"second.jpg"),third=photo(day:"2026-12-11",name:"third.jpg")
        var old=BirdBatch(photos:[first]);old.confirmedSpecies=Candidate("User selected",score:0.9);old.confirmedPhotoID=first.id
        let remove=BirdBatch(photos:[second]),keep=BirdBatch(photos:[third])
        store.batches=[old,remove,keep];store.persist()
        for photo in [first,second,third] { try Data([1,2,3]).write(to:store.folder.appendingPathComponent(photo.localFile)) }
        let external=root.appendingPathComponent("album-original.jpg");try Data([4,5]).write(to:external)
        store.selectDate("2026-12-11");XCTAssertEqual(store.visibleBatches.count,2)
        store.moveBatch(-1);XCTAssertEqual(store.selectedBatch,remove.id)
        store.moveBatch(-1);XCTAssertEqual(store.selectedBatch,remove.id)
        try store.deleteBatch(id:remove.id,expectedPhotoIDs:[second.id])
        XCTAssertEqual(store.visibleBatches.map(\.id),[keep.id]);XCTAssertEqual(store.selectedBatch,keep.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath:store.folder.appendingPathComponent(second.localFile).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:store.folder.appendingPathComponent(first.localFile).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:external.path))
        let saved=try JSONDecoder().decode([BirdBatch].self,from:Data(contentsOf:root.appendingPathComponent("records.json")))
        XCTAssertEqual(saved.count,2);XCTAssertEqual(saved.first?.confirmedSpecies?.id,"User selected");XCTAssertEqual(saved.first?.confirmedPhotoID,first.id)
    }
    func testRejectsStaleDeletionSnapshotAndUnownedPaths() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=BirdStore(rootURL:root);var p=photo(day:nil,name:"test.jpg")
        let file=store.folder.appendingPathComponent(p.localFile);try Data([1]).write(to:file)
        var batch=BirdBatch(photos:[p]);store.batches=[batch];store.persist()
        let index=root.appendingPathComponent("records.json"),before=try Data(contentsOf:index)
        XCTAssertThrowsError(try store.deleteBatch(id:batch.id,expectedPhotoIDs:[]))
        XCTAssertEqual(try Data(contentsOf:index),before);XCTAssertTrue(FileManager.default.fileExists(atPath:file.path))
        p.localFile="../outside.jpg";batch.photos=[p];store.batches=[batch]
        XCTAssertThrowsError(try store.deleteBatch(id:batch.id,expectedPhotoIDs:[p.id]))
        XCTAssertEqual(store.batches.count,1)
    }
    func testSaveFailureNeverDeletesPhotoFiles() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=BirdStore(rootURL:root),photo=photo(day:nil,name:"test.jpg")
        let batch=BirdBatch(photos:[photo]);store.batches=[batch]
        let file=store.folder.appendingPathComponent(photo.localFile);try Data([1]).write(to:file)
        try FileManager.default.createDirectory(at:root.appendingPathComponent("records.json"),withIntermediateDirectories:false)
        XCTAssertThrowsError(try store.deleteBatch(id:batch.id,expectedPhotoIDs:[photo.id]))
        XCTAssertEqual(store.batches.count,1);XCTAssertTrue(FileManager.default.fileExists(atPath:file.path))
    }
    func testUndatedPhotosAreSeparateFromTheirReceiptDay() {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=BirdStore(rootURL:root),unknown=BirdBatch(photos:[photo(day:nil,name:"unknown.jpg")])
        store.batches=[unknown,BirdBatch(photos:[photo(day:"2026-12-11",name:"known.jpg")])]
        store.selectDate("2026-12-11");XCTAssertEqual(store.visibleBatches.count,1)
        store.selectDate(nil);XCTAssertEqual(store.visibleBatches.map(\.id),[unknown.id])
    }
    func testDirectSpeciesAndPhotoDecisionsRestoreIndependently() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=BirdStore(rootURL:root)
        let high=Candidate("High",score:0.7),low=Candidate("Low",score:0.25)
        var first=photo(day:"2026-12-11",name:"first.jpg"),second=photo(day:"2026-12-11",name:"second.jpg")
        for index in 0..<2 {
            let birds=[RecognizedBird(id:"bird-1",box:BirdBox(x:0,y:0,width:1,height:1),candidates:[high,low])]
            if index==0 { first.result?.birds=birds;first.result?.candidates=[high,low] }
            else { second.result?.birds=birds;second.result?.candidates=[high,low] }
        }
        let batch=BirdBatch(photos:[first,second]),other=BirdBatch(photos:[photo(day:"2026-12-11",name:"other.jpg")])
        store.batches=[batch,other];store.select(batch)
        XCTAssertEqual(store.currentBatch?.selectedCandidate(for:first,birdID:"bird-1")?.id,"High")
        store.confirmSpecies(low)
        XCTAssertNil(store.currentBatch?.confirmedPhotoID)
        store.movePhoto(1);store.confirmPhoto()
        XCTAssertEqual(store.currentBatch?.confirmedSpecies?.id,"Low")
        store.select(other);store.select(store.batches[0])
        XCTAssertEqual(store.currentPhoto?.id,second.id)
        XCTAssertEqual(store.currentBatch?.selectedCandidate(for:second,birdID:store.currentBird?.id)?.id,"Low")
        XCTAssertEqual(store.currentBatch?.displayCandidates(for:second).map(\.id),["High","Low"])
        let reopened=BirdStore(rootURL:root);reopened.select(reopened.batches[0])
        XCTAssertEqual(reopened.currentPhoto?.id,second.id)
        XCTAssertEqual(reopened.currentBatch?.confirmedSpeciesPhotoID,first.id)
        XCTAssertEqual(reopened.currentBatch?.confirmedPhotoBirdID,"bird-1")
        XCTAssertEqual(reopened.currentBatch?.selectedCandidate(for:second)?.id,"Low")
    }
    func testDateListContainsOnlyPopulatedDaysAndFollowsDeletion() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=BirdStore(rootURL:root)
        let old=BirdBatch(photos:[photo(day:"2026-12-10",name:"old.jpg")])
        let latest=BirdBatch(photos:[photo(day:"2026-12-11",name:"latest.jpg")])
        let unknown=BirdBatch(photos:[photo(day:nil,name:"unknown.jpg")])
        store.batches=[old,latest,unknown,BirdBatch(photos:[])];store.select(latest)
        XCTAssertEqual(store.dateOptions.map(\.id),["2026-12-11","2026-12-10","undated"])
        try store.deleteBatch(id:latest.id,expectedPhotoIDs:Set(latest.photos.map(\.id)))
        XCTAssertEqual(store.dateOptions.map(\.id),["2026-12-10","undated"])
        XCTAssertEqual(store.selectedDateKey,"2026-12-10");XCTAssertEqual(store.currentBatch?.id,old.id)
        try store.deleteBatch(id:old.id,expectedPhotoIDs:Set(old.photos.map(\.id)))
        XCTAssertNil(store.selectedDateKey);XCTAssertEqual(store.currentBatch?.id,unknown.id)
    }


    func testEnteredNamesAndDailyChoicesPersistSeparately() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BirdStore(rootURL: root)
        let day = "2000-01-02"
        var first = photo(day: day, name: "demo1.jpg"), second = photo(day: day, name: "demo2.jpg")
        let box = BirdBox(x: 0.2, y: 0.1, width: 0.7, height: 0.6)
        let bird = RecognizedBird(id: "target", box: box, candidates: [Candidate("A", score: 0.9)])
        first.result?.birds = [bird]; second.result?.birds = [bird]
        let batch = BirdBatch(photos: [first, second])
        store.batches = [batch]; store.select(batch); store.confirmPhoto()
        store.setSpecies(try XCTUnwrap(Candidate.entered("  测试名称 ", matching: [])), batchID: batch.id, photoID: second.id, bird: bird)
        let session = BirdShareSession(date: day, batches: store.batches, folder: store.folder)
        let a = BirdTarget(photoID: first.id, box: box), b = BirdTarget(photoID: second.id, box: box)
        let quality = BirdQuality(width: 100, height: 100, sharpness: nil)
        let group = try XCTUnwrap(DaySummary(batches: session.batches, date: day, qualities: [a: quality, b: quality]).groups.first)
        XCTAssertEqual(group.ranked.count, 2)
        let index = root.appendingPathComponent("records.json"), before = try Data(contentsOf: index)
        try session.saveSelections(DailySelections(choices: [group.id: try XCTUnwrap(group.choice(for: b))]))
        XCTAssertEqual(try Data(contentsOf: index), before)
        let restored = BirdStore(rootURL: root)
        XCTAssertEqual(restored.currentBatch?.confirmedSpecies?.chineseName, "测试名称")
        XCTAssertEqual(restored.currentBatch?.confirmedSpeciesPhotoID, second.id)
        XCTAssertEqual(restored.currentBatch?.confirmedPhotoID, first.id)
        let reopened = BirdShareSession(date: day, batches: restored.batches, folder: restored.folder)
        XCTAssertEqual(group.selected(try reopened.loadSelections().choices[group.id]).id, b)
        XCTAssertTrue(try BirdShareSession(date: nil, batches: [], folder: restored.folder).loadSelections().choices.isEmpty)
    }

    func testSummaryRenamePersistsTheCorrectCropsAndMovesOnlyTheirPick() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BirdStore(rootURL: root)
        let day = "2000-01-02"
        let box = BirdBox(x: 0, y: 0, width: 0.5, height: 0.5)
        var first = photo(day: day, name: "first.jpg"), next = photo(day: day, name: "next.jpg")
        let bird = RecognizedBird(id: "bird", box: box, candidates: [Candidate("Incorrect", score: 0.9)])
        first.result?.birds = [bird]
        next.result?.birds = [bird]
        store.batches = [BirdBatch(photos: [first])]
        let session = BirdShareSession(date: day, batches: store.batches, folder: store.folder)
        let target = BirdTarget(photoID: first.id, box: box)
        let quality = [target: BirdQuality(width: 300, height: 300, sharpness: nil)]
        let summary = DaySummary(batches: session.batches, date: day, qualities: quality)
        let group = try XCTUnwrap(summary.groups.first)
        let picks = [group.id: try XCTUnwrap(group.choice(for: target))]
        let original = DailySelections(choices: picks, counts: [group.id: 4])
        try session.saveSelections(original)
        store.batches[0].photos.append(next)
        let name = try XCTUnwrap(Candidate.entered("更正鸟名", matching: []))
        // Simulate a failed records write after moving a hand-picked image.
        let blocked = root.appendingPathComponent("records.json")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.renameSummaryGroup(group, to: name, session: session, summary: summary, selections: original))
        XCTAssertEqual(try session.loadSelections(), original)
        XCTAssertEqual(store.batches.first?.displayTitle, "Incorrect")
        try FileManager.default.moveItem(at: blocked, to: root.appendingPathComponent("blocked"))

        let updated = try store.renameSummaryGroup(group, to: name, session: session, summary: summary, selections: original)
        XCTAssertEqual(updated.session.batches.first?.photos.count, 1)
        XCTAssertEqual(updated.session.batches.first?.displayTitle, name.chineseName)
        let restored = BirdStore(rootURL: root)
        XCTAssertEqual(restored.batches.first?.photos.count, 2)
        XCTAssertEqual(restored.batches.first?.selectedCandidate(for: first, birdID: bird.id)?.id, name.id)
        XCTAssertEqual(restored.batches.first?.selectedCandidate(for: next, birdID: bird.id)?.id, "Incorrect")
        XCTAssertEqual(try session.loadSelections(), updated.selections)
        XCTAssertEqual(updated.selections.choices[name.id]?.target, target)
        XCTAssertNil(updated.selections.choices[group.id])
        XCTAssertEqual(updated.selections.counts, [name.id: 4])
        XCTAssertThrowsError(try store.renameSummaryGroup(group, to: name, session: session, summary: summary, selections: original))
        XCTAssertEqual(try session.loadSelections(), updated.selections)
    }
}
