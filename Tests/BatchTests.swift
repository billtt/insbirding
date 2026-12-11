import XCTest
@testable import InsBirdingCore
final class BatchTests: XCTestCase {
    func testRemovedBirdReferencesFollowSurvivorWithoutChangingDecisions() {
        let p=multiPhoto()
        var b=BirdBatch(photos:[p]);b.confirmedPhotoID=p.id;b.confirmedPhotoBirdID="bird-1"
        b.confirmedSpecies=Candidate("Chosen",score:0.8);b.confirmedSpeciesPhotoID=p.id;b.confirmedSpeciesBirdID="bird-1"
        b.remapBirdReferences(photoID:p.id,aliases:["bird-1":"bird-2"])
        XCTAssertEqual(b.confirmedPhotoBirdID,"bird-2");XCTAssertEqual(b.confirmedSpeciesBirdID,"bird-2")
        XCTAssertEqual(b.confirmedPhotoID,p.id);XCTAssertEqual(b.confirmedSpecies?.id,"Chosen")
        b.remapBirdReferences(photoID:UUID(),aliases:["bird-2":"bird-3"])
        XCTAssertEqual(b.confirmedPhotoBirdID,"bird-2")
    }
    func testLegacyImplicitPrimaryReferenceAlsoFollowsAlias() {
        let p=multiPhoto();var b=BirdBatch(photos:[p]);b.confirmedPhotoID=p.id;b.confirmedSpeciesPhotoID=p.id
        b.remapBirdReferences(photoID:p.id,aliases:["bird-1":"bird-2","bird-2":"bird-3"])
        XCTAssertEqual(b.confirmedPhotoBirdID,"bird-3");XCTAssertEqual(b.confirmedSpeciesBirdID,"bird-3")
    }
    func multiPhoto() -> BirdPhoto {
        var p=photo(1,0.9)
        let first=BirdBox(x:0.1,y:0.1,width:0.6,height:0.6)
        let second=BirdBox(x:0.2,y:0.2,width:0.2,height:0.2)
        p.result?.box=first
        p.result?.birds=[RecognizedBird(id:"bird-1",box:first,candidates:[Candidate("A",score:0.9)]),RecognizedBird(id:"bird-2",box:second,candidates:[Candidate("B",score:0.7),Candidate("C",score:0.2)])]
        p.result?.detectionCount=2
        return p
    }
    func testSwitchingBirdsKeepsIndependentCandidates() {
        let p=multiPhoto()
        var b=BirdBatch(photos:[p]);b.confirmedSpecies=Candidate("A",score:0.9)
        b.confirmedSpeciesPhotoID=p.id;b.confirmedSpeciesBirdID="bird-1"
        XCTAssertEqual(b.orderedCandidates(for:p,birdID:"bird-2").map(\.id),["B","C"])
        XCTAssertFalse(b.speciesApplies(to:p,birdID:"bird-2"))
        XCTAssertEqual(b.selectedCandidate(for:p,birdID:"bird-2")?.id,"B")
        XCTAssertTrue(b.speciesApplies(to:p,birdID:"bird-1"))
    }
    func testBirdTargetsPersistIndependentlyAndExport() throws {
        let p=multiPhoto()
        var b=BirdBatch(photos:[p]);b.confirmedPhotoID=p.id;b.confirmedPhotoBirdID="bird-2"
        b.confirmedSpecies=Candidate("A",score:0.9);b.confirmedSpeciesPhotoID=p.id;b.confirmedSpeciesBirdID="bird-1"
        let decoded=try JSONDecoder().decode(BirdBatch.self,from:JSONEncoder().encode(b))
        XCTAssertEqual(decoded.preferredBird(for:decoded.photos[0])?.id,"bird-2")
        XCTAssertEqual(decoded.confirmedSpeciesBirdID,"bird-1")
        let csv=RecordExport.csv([decoded])
        XCTAssertTrue(csv.contains("representative_bird_id"));XCTAssertTrue(csv.contains("\"bird-2\",\"bird-1\",\"2\""))
    }
    func testLegacyBirdResultAndOverlappingBoxSelection() throws {
        var p=multiPhoto();p.result?.birds=nil
        let decoded=try JSONDecoder().decode(BirdPhoto.self,from:JSONEncoder().encode(p))
        XCTAssertEqual(decoded.result?.detectedBirds.first?.id,"bird-1")
        XCTAssertEqual(decoded.result?.detectedBirds.first?.candidates.first?.id,"A")
        let birds=multiPhoto().result!.detectedBirds
        XCTAssertEqual(BirdHitTest.selectedID(x:0.3,y:0.3,birds:birds,currentID:nil),"bird-2")
        XCTAssertEqual(BirdHitTest.selectedID(x:0.3,y:0.3,birds:birds,currentID:"bird-2"),"bird-1")
        XCTAssertNil(BirdHitTest.selectedID(x:0.9,y:0.9,birds:birds,currentID:"bird-1"))
    }
    func photo(_ n: Int, _ score: Double, _ species: String = "A") -> BirdPhoto {
        var p = BirdPhoto(filename: String(format:"DSC%05d.JPG",n), localFile:"test.jpg")
        p.result = Recognition(sha256:"\(n)", capturedAt:"2026-12-11T12:00:00.\(String(format:"%03d",n))", groupingEvidence:"test", candidates:[Candidate(species,score:score)], detectionCount:1, model:"test",seconds:0)
        return p
    }
    func testFirstOverThresholdInCaptureOrderNotArrival() {
        let b = BirdBatch(photos:[photo(3,0.99),photo(1,0.7),photo(2,0.81)])
        XCTAssertEqual(b.automaticPhoto?.filename,"DSC00002.JPG")
    }
    func testExactly80DoesNotShortCircuitAndFallbackMaximum() {
        let b = BirdBatch(photos:[photo(1,0.8),photo(2,0.82)])
        XCTAssertEqual(b.automaticPhoto?.filename,"DSC00002.JPG")
        XCTAssertEqual(BirdBatch(photos:[photo(1,0.3),photo(2,0.7)]).automaticPhoto?.filename,"DSC00002.JPG")
    }
    func testIndependentConfirmationsSurviveLateArrival() {
        var b = BirdBatch(photos:[photo(2,0.9),photo(3,0.95)])
        b.confirmedPhotoID = b.photos[1].id
        b.confirmedSpecies = Candidate("Chosen",score:0.2)
        b.photos.append(photo(1,0.99,"New"))
        XCTAssertEqual(b.representative?.filename,"DSC00003.JPG")
        XCTAssertEqual(b.species?.scientificName,"Chosen")
        b.confirmedPhotoID = nil
        XCTAssertEqual(b.species?.scientificName,"Chosen")
        XCTAssertEqual(b.representative?.filename,"DSC00001.JPG")
    }
    func testMissingResultsAndPersistence() throws {
        let b = BirdBatch(photos:[BirdPhoto(filename:"unknown.jpg",localFile:"x")])
        XCTAssertNil(b.species); XCTAssertTrue(b.needsGroupingReview)
        let c = try JSONDecoder().decode(BirdBatch.self, from:JSONEncoder().encode(b))
        XCTAssertEqual(c.representative?.filename,"unknown.jpg")
    }
    func testFailureAndNoBirdAreNotShownAsWaiting() {
        var p=BirdPhoto(filename:"test.JPG",localFile:"x")
        XCTAssertEqual(BirdBatch(photos:[p]).displayTitle,"等待识别")
        p.error="Unsupported image"
        XCTAssertEqual(BirdBatch(photos:[p]).displayTitle,"识别失败，待重试")
        p=photo(1,0.5);p.result?.candidates=[];p.result?.detectionCount=0
        XCTAssertEqual(BirdBatch(photos:[p]).displayTitle,"未检测到鸟")
    }
    func testCandidateStripKeepsScoreOrderAndSelectsConfirmedSpecies() {
        var p=photo(1,0.9)
        p.result?.candidates=[Candidate("Low",score:0.2),Candidate("High",score:0.9),Candidate("Mid",score:0.6)]
        var b=BirdBatch(photos:[p])
        XCTAssertEqual(b.orderedCandidates(for:p).map(\.id),["High","Mid","Low"])
        XCTAssertEqual(b.selectedCandidate(for:p)?.id,"High")
        b.confirmedSpecies=Candidate("Low",score:0.2)
        XCTAssertEqual(b.orderedCandidates(for:p).map(\.id),["High","Mid","Low"])
        XCTAssertEqual(b.selectedCandidate(for:p)?.id,"Low")
        b.confirmedSpecies=Candidate("Other photo",score:0.8)
        XCTAssertEqual(b.orderedCandidates(for:p).map(\.id),["High","Mid","Low","Other photo"])
        XCTAssertEqual(b.selectedCandidate(for:p)?.id,"Other photo")
    }
    func testSonyRetrySuffixKeepsRawMatchAndOriginalFilename() {
        var p=photo(1,0.9);p.filename="DSC03052_1.JPG";p.result?.burstKey="sony-burst"
        XCTAssertEqual(p.rawStemHint,"DSC03052")
        let csv=RecordExport.csv([BirdBatch(photos:[p])])
        XCTAssertTrue(csv.contains("\"DSC03052_1.JPG\""));XCTAssertTrue(csv.contains("\"DSC03052\""))
        p.result?.burstKey=nil
        XCTAssertEqual(p.rawStemHint,"DSC03052_1")
    }
    func testVisibleCandidatesStopAfterCrossing95Percent() {
        var p=photo(1,0.7);p.result?.candidates=[Candidate("A",score:0.7),Candidate("B",score:0.25),Candidate("C",score:0.04)]
        let b=BirdBatch(photos:[p]);XCTAssertEqual(b.displayCandidates(for:p).map(\.id),["A","B"])
        p.result?.candidates=[Candidate("A",score:0.96),Candidate("B",score:0.02)]
        XCTAssertEqual(BirdBatch(photos:[p]).displayCandidates(for:p).map(\.id),["A"])
        p.result?.candidates=[Candidate("A",score:0.4),Candidate("B",score:0.3),Candidate("C",score:0.1)]
        XCTAssertEqual(BirdBatch(photos:[p]).displayCandidates(for:p).count,3)
    }
    func testConfirmedDecisionRemainsVisibleWithoutMovingOrCountingHistoricalScore() {
        var p=photo(1,0.7);p.result?.candidates=[Candidate("A",score:0.7),Candidate("B",score:0.25),Candidate("C",score:0.04)]
        var b=BirdBatch(photos:[p]);b.confirmedSpecies=Candidate("Historical",score:0.99)
        XCTAssertEqual(b.displayCandidates(for:p).map(\.id),["A","B","Historical"])
        b.confirmedSpecies=Candidate("C",score:0.99)
        XCTAssertEqual(b.displayCandidates(for:p).map(\.id),["A","B","C"])
        XCTAssertEqual(p.result?.candidates.count,3)
    }
    func testDateGroupingUsesCameraDateNotReceptionDate() {
        var p=photo(1,0.9);p.result?.capturedAt="2026-12-10T23:59:59.999+08:00"
        XCTAssertEqual(BirdBatch(photos:[p]).dateKey,"2026-12-10")
        p.result?.capturedAt=nil;XCTAssertNil(BirdBatch(photos:[p]).dateKey)
    }
    func testNegativeCoordinatesRemainNumeric() {
        var p=photo(1,0.9);p.result?.latitude = -12.5;p.result?.longitude = -45.5
        let csv=RecordExport.csv([BirdBatch(photos:[p])])
        XCTAssertTrue(csv.contains("\"-12.5\""));XCTAssertFalse(csv.contains("'-12.5"))
    }
    func testExportIncludesFlagsAndQuotes() {
        var b = BirdBatch(photos:[photo(1,0.91)])
        b.photos[0].filename = "a,\"b.JPG"
        let csv = RecordExport.csv([b])
        XCTAssertTrue(csv.contains("a,\"\"b.JPG")); XCTAssertTrue(csv.contains("species_confirmed"))
        XCTAssertFalse(csv.contains("data:image"))
    }
}
