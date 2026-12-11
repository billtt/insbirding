import XCTest
@testable import InsBirdingCore
final class LocalPipelineTests:XCTestCase {
    func testSyntheticSonyThreeBurstsAndCaptureTimes()throws {
        struct Sample:Decodable { let filename:String;let batch:Int;let capturedAt:String }
        let root=Bundle.module.url(forResource:"Fixtures",withExtension:nil)!
        let samples=try JSONDecoder().decode([Sample].self,from:Data(contentsOf:root.appendingPathComponent("expected.json")))
        var keys:[Int:Set<String>]=[:],sequences:[Int:[Int]]=[:]
        for sample in samples {
            let url=root.appendingPathComponent(URL(fileURLWithPath:sample.filename).deletingPathExtension().lastPathComponent+".exif")
            let data=try Data(contentsOf:url),m=PhotoMetadata.read(data,filename:sample.filename)
            XCTAssertEqual(m.capturedAt,sample.capturedAt,sample.filename)
            let key=try XCTUnwrap(m.burstKey,sample.filename),sequence=try XCTUnwrap(m.sequenceNumber,sample.filename)
            keys[sample.batch,default:[]].insert(key);sequences[sample.batch,default:[]].append(sequence)
            XCTAssertEqual(PhotoMetadata.read(data,filename:sample.filename.replacingOccurrences(of:".JPG",with:"_1.JPG")).burstKey,key)
            for cut in [0,1,2,4,128,data.count-10] { XCTAssertNil(PhotoMetadata.read(data.prefix(cut),filename:sample.filename).burstKey) }
        }
        XCTAssertEqual(keys.count,3);XCTAssertEqual(Set(keys.values.flatMap{$0}).count,3)
        for (batch,count) in [(1,13),(2,10),(3,11)] {
            XCTAssertEqual(keys[batch]?.count,1);XCTAssertEqual(sequences[batch]?.sorted(),Array(1...count))
        }
    }
    func testSouthernWesternGPSAndBothTIFFByteOrders()throws {
        for name in ["gps-le","gps-be"] {
            let data=try Data(contentsOf:Bundle.module.url(forResource:"Fixtures",withExtension:nil)!.appendingPathComponent(name+".exif"))
            let metadata=PhotoMetadata.read(data,filename:"sample.JPG")
            XCTAssertEqual(metadata.latitude,-12.5);XCTAssertEqual(metadata.longitude,-45.25)
            XCTAssertNil(metadata.capturedAt);XCTAssertNil(metadata.burstKey)
        }
    }
    func testIdleAutoFollowRequiresTenSecondsWithoutTouch() {
        var policy=IdleBatchFollowing(now:100)
        XCTAssertFalse(policy.allowsNewBatch(at:109.99));XCTAssertTrue(policy.allowsNewBatch(at:110))
        policy.interaction(now:111,touching:true)
        XCTAssertFalse(policy.allowsNewBatch(at:200))
        policy.interaction(now:201,touching:false)
        XCTAssertFalse(policy.allowsNewBatch(at:210.9));XCTAssertTrue(policy.allowsNewBatch(at:211))
        policy.interaction(now:212);XCTAssertFalse(policy.allowsNewBatch(at:213))
    }
    func testNestedDuplicateUsesTighterBoxButKeepsWeakHeadAndOtherSpecies() {
        func bird(_ id:String,_ box:BirdBox,_ score:Double,_ name:String="A")->RecognizedBird { RecognizedBird(id:id,box:box,candidates:[Candidate(name,score:0.9)],detectionScore:score) }
        let outer=bird("outer",BirdBox(x:0.1,y:0.1,width:0.8,height:0.8),0.9)
        let inner=bird("inner",BirdBox(x:0.2,y:0.2,width:0.4,height:0.4),0.85)
        let result=BirdDeduplication.suppressNested([outer,inner]);XCTAssertEqual(result.birds.map(\.id),["inner"]);XCTAssertEqual(result.aliases,["outer":"inner"])
        var weak=inner;weak.detectionScore=0.3
        XCTAssertEqual(BirdDeduplication.suppressNested([outer,weak]).birds.map(\.id),["outer"])
        var other=inner;other.candidates=[Candidate("B",score:0.9)]
        XCTAssertEqual(BirdDeduplication.suppressNested([outer,other]).birds.count,2)
    }
}
