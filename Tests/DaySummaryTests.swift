import XCTest
@testable import InsBirdingCore

final class DaySummaryTests: XCTestCase {
    let day = "2000-01-02"
    let box = BirdBox(x: 0, y: 0, width: 0.3, height: 0.4)
    let secondBox = BirdBox(x: 0.5, y: 0, width: 0.2, height: 0.5)
    var measurements: [BirdTarget: BirdQuality] = [:]

    func photo(_ filename: String, species: [String], pixels: Int, focus: Double? = nil) -> BirdPhoto {
        var photo = BirdPhoto(filename: filename, localFile: filename)
        let birds = species.enumerated().map { index, name in
            let rect = index == 0 ? box : secondBox
            measurements[BirdTarget(photoID: photo.id, box: rect)] = BirdQuality(width: pixels, height: pixels, sharpness: focus)
            return RecognizedBird(id: "bird-\(index+1)", box: rect, candidates: [Candidate(name, score: 0.9)])
        }
        var metadata = PhotoMetadata.read(Data(), filename: filename)
        metadata.capturedAt = day + "T10:00:00"
        photo.result = Recognition(sha256: "synthetic", metadata: metadata, birds: birds, rawDetectionCount: birds.count,
                                   aliases: [:], model: "synthetic", seconds: 0)
        return photo
    }

    func groups(_ batches: [BirdBatch]) -> [SpeciesSummary] {
        DaySummary(batches: batches, date: day, qualities: measurements).groups
    }

    func testCountSumsPeriodPeaksWithoutAddingRepeatedFrames() throws {
        func shot(_ time: String, _ names: [String]) -> BirdPhoto {
            var record = photo("synthetic-" + time, species: names, pixels: 350)
            record.result?.capturedAt = day + "T" + time
            return record
        }
        let first = shot("08:00:00", ["A", "A"])
        let repeatShot = shot("08:00:01", ["A", "A"])
        let mixed = shot("08:05:01", ["A", "B"])
        let last = shot("08:10:01.12", ["A"])
        let unknown = shot("25:00:00", ["A"])
        let tiny = photo("ignored", species: ["A"], pixels: 30)
        let bursts = [BirdBatch(photos: [first, repeatShot]), BirdBatch(photos: [mixed]),
                      BirdBatch(photos: [last]), BirdBatch(photos: [unknown, tiny])]
        let summary = DaySummary(batches: bursts, date: day, qualities: measurements)
        let a = try XCTUnwrap(summary.groups.first { $0.id == "a" })
        XCTAssertEqual(a.estimate.simultaneous, 2)
        XCTAssertEqual(a.estimate.periods.map(\.peak), [2, 1])
        XCTAssertEqual(a.estimate.total, 3)
        var selections = DailySelections()
        XCTAssertEqual(selections.count(for: a), 3)
        let draft = ChecklistDraft(date: day, groups: [a], selections: selections)
        XCTAssertEqual(draft.entries.first?.quickEntry(withCount: true), "3 A")
        XCTAssertEqual(draft.entries.first?.count, 3)
        XCTAssertEqual(draft.entries.first?.estimated, true)
        selections.counts[a.id] = 2
        XCTAssertEqual(ChecklistDraft.Entry(group: a, selections: selections).count, 2)
        selections.counts[a.id] = nil
        XCTAssertEqual(selections.count(for: a), 3)
        XCTAssertEqual(a.estimate.periods.map(\.timeRange), ["08:00 – 08:05", "08:10"])
        XCTAssertEqual(a.estimate.missingTimes, 1)
        XCTAssertEqual(summary.groups.last?.estimate.simultaneous, 1)
        XCTAssertEqual(groups([BirdBatch(photos: [first, last])])[0].estimate.periods.count, 1)
        let noClock = shot("unknown", ["A", "A"])
        let untimed = try XCTUnwrap(groups([BirdBatch(photos: [unknown, noClock])]).first)
        XCTAssertTrue(untimed.estimate.periods.isEmpty)
        XCTAssertEqual(untimed.estimate.total, 2)
    }

    func testOnlyGapsLongerThanFiveMinutesStartNewPeriods() throws {
        func batch(_ time: String) -> BirdBatch {
            var shot = photo(time, species: ["A"], pixels: 240)
            shot.result?.capturedAt = day + "T" + time
            return BirdBatch(photos: [shot])
        }
        let first = batch("08:00:00.500")
        for (time, count) in [("08:04:59", 1), ("08:05:00.499", 1), ("08:05:00.500", 1),
                              ("08:05:00.501", 2), ("08:05:01", 2)] {
            let group = try XCTUnwrap(groups([batch(time), first]).first)
            XCTAssertEqual(group.estimate.periods.count, count, time)
            XCTAssertEqual(group.estimate.simultaneous, 1)
            XCTAssertEqual(DailySelections().count(for: group), count, time)
        }
    }

    func testDailyCountsSurvivePicksRenamingAndMerging() throws {
        let photo = photo("flock", species: ["A", "B"], pixels: 360)
        let batches = [BirdBatch(photos: [photo])]
        let summary = DaySummary(batches: batches, date: day, qualities: measurements)
        let a = try XCTUnwrap(summary.groups.first)
        let legacy = [a.id: try XCTUnwrap(a.choice(for: a.best.id))]
        var state = try JSONDecoder().decode(DailySelections.self, from: JSONEncoder().encode(legacy))
        XCTAssertEqual(state.choices, legacy)
        XCTAssertEqual(state.count(for: a), 1)
        state.counts = ["a": 5, "b": 3]
        state.choices = [:]
        XCTAssertEqual(try JSONDecoder().decode(DailySelections.self, from: JSONEncoder().encode(state)), state)
        let b = Candidate("B", score: 0)
        let combined = state.renaming(a, to: b, in: summary)
        XCTAssertEqual(combined.counts, ["b": 5])
        let corrected = try XCTUnwrap(a.correcting(to: b, on: day, in: batches))
        let merged = try XCTUnwrap(groups(corrected).first)
        XCTAssertEqual(merged.estimate.simultaneous, 2)
        XCTAssertEqual(combined.count(for: merged), 5)
        XCTAssertEqual(state.renaming(a, to: Candidate("C", score: 0), in: summary).counts, ["c": 5, "b": 3])
    }

    func testChecklistClipboardOnlyIncludesChosenNamesDateAndCounts() throws {
        var photo = photo("no-filename-in-clipboard", species: ["A", "B"], pixels: 360)
        photo.result?.latitude = 12.34
        photo.result?.birds?[0].candidates[0].ebirdCode = "sample1"
        let a = try XCTUnwrap(groups([BirdBatch(photos: [photo])]).first)
        let draft = ChecklistDraft(date: day, groups: [a], selections: DailySelections(counts: ["a": 7]))
        let item = try XCTUnwrap(draft.entries.first)
        XCTAssertFalse(item.estimated)
        XCTAssertEqual(item.quickEntry(withCount: true), "7 A")
        XCTAssertEqual(item.quickEntry(withCount: false), "A")
        let text = try draft.text()
        XCTAssertTrue(text.contains("sample1"))
        XCTAssertFalse(text.contains("12.34"))
        XCTAssertFalse(text.contains(photo.filename))
        XCTAssertFalse(text.contains(photo.id.uuidString))
        XCTAssertFalse(text.contains("\"B\""))
    }

    func testEveryBoxAndFrameWithKnownSpeciesOnSelectedDateOnly() throws {
        let first = photo("A", species: ["A", "B"], pixels: 360)
        let second = photo("B", species: ["A"], pixels: 480)
        var other = photo("C", species: ["C"], pixels: 800)
        other.result?.capturedAt = "2000-01-03T11:00:00"
        let empty = photo("D", species: [], pixels: 2000)
        var noName = photo("E", species: ["E"], pixels: 2000)
        noName.result?.birds?[0].candidates = []
        var batch = BirdBatch(photos: [first, second, other, empty, noName])
        batch.confirmedPhotoID = first.id
        batch.confirmedPhotoBirdID = "bird-2"
        let result = groups([batch])
        XCTAssertEqual(result.map(\.id), ["a", "b"])
        XCTAssertEqual(result[0].ranked.map(\.id.photoID), [second.id, first.id])
        XCTAssertEqual(result[1].best.id.box, secondBox)
        XCTAssertEqual(result[1].best.item.birdID, "bird-2")
        let config = BirdShareConfiguration(date: day, title: "", batches: [batch], summaryItems: result.map(\.best.item))
        let decoded = try JSONDecoder().decode(BirdShareConfiguration.self, from: config.jsonData())
        XCTAssertEqual(decoded.selections.map(\.representativePhotoID), [second.id, first.id])
        XCTAssertEqual(decoded.selections.map(\.box), [box, secondBox])
        XCTAssertEqual(decoded.batches[0].confirmedPhotoID, first.id)
    }

    func testManualCorrectionOnlyAppliesToTargetAndNamesAreTrimmed() throws {
        let multi = photo("A", species: ["A", "B"], pixels: 360)
        var batch = BirdBatch(photos: [multi])
        batch.confirmedSpeciesPhotoID = multi.id
        batch.confirmedSpeciesBirdID = "bird-2"
        batch.confirmedSpecies = Candidate.entered("  自定鸟名\n", matching: [])
        let result = groups([batch])
        XCTAssertEqual(result.map(\.best.item.name), ["A", "自定鸟名"])
        XCTAssertEqual(result[1].best.item.species?.scientificName, "")
        XCTAssertNil(Candidate.entered("  ", matching: []))
        var known = Candidate("Species", score: 0.4)
        known.chineseName = "已知鸟"
        XCTAssertEqual(Candidate.entered(" 已知鸟", matching: [known]), known)
        XCTAssertEqual(Candidate.entered("species", matching: [known]), known)
    }

    func testAutomaticUpdatesAndManualChoiceOnlyFlagsNewBetterShots() throws {
        let first = photo("A", species: ["A"], pixels: 400)
        let oldBest = photo("B", species: ["A"], pixels: 480)
        let original = BirdBatch(photos: [first, oldBest])
        let initial = try XCTUnwrap(groups([original]).first)
        XCTAssertEqual(initial.selected(nil).id.photoID, oldBest.id)
        let pin = try XCTUnwrap(initial.choice(for: try XCTUnwrap(initial.ranked.dropFirst().first).id))
        XCTAssertTrue(initial.betterPhotos(than: pin).isEmpty)

        let small = photo("C", species: ["A"], pixels: 200)
        let new = photo("D", species: ["A"], pixels: 440)
        let large = photo("E", species: ["A"], pixels: 640)
        let added = BirdBatch(photos: [small, new, large])
        let current = try XCTUnwrap(groups([original, added]).first)
        XCTAssertEqual(current.selected(nil).id.photoID, large.id)
        XCTAssertEqual(current.selected(pin).id.photoID, first.id)
        XCTAssertEqual(current.betterPhotos(than: pin), [new.id, large.id])
        let kept = try XCTUnwrap(current.choice(for: pin.target))
        XCTAssertTrue(current.betterPhotos(than: kept).isEmpty)
        XCTAssertEqual(groups([added]).first?.selected(kept).id.photoID, large.id)
        let export = BirdShareConfiguration(date: day, title: "", batches: [original, added], summaryItems: [current.selected(pin).item])
        XCTAssertEqual(export.selections.map(\.representativePhotoID), [first.id])
    }

    func testSharpnessCanOutweighSizeAndNewGeometryCannotHijackChoice() throws {
        let sharp = photo("A", species: ["A"], pixels: 400, focus: 0.9)
        let blurred = photo("B", species: ["A"], pixels: 600, focus: 0.15)
        let initial = try XCTUnwrap(groups([BirdBatch(photos: [blurred, sharp])]).first)
        XCTAssertEqual(initial.best.id.photoID, sharp.id)
        let choice = try XCTUnwrap(initial.choice(for: try XCTUnwrap(initial.ranked.dropFirst().first).id))
        var changed = blurred
        changed.result?.birds?[0].box = secondBox
        measurements[BirdTarget(photoID: blurred.id, box: secondBox)] = BirdQuality(width: 320, height: 320, sharpness: nil)
        let current = try XCTUnwrap(groups([BirdBatch(photos: [changed, sharp])]).first)
        XCTAssertEqual(current.selected(choice).id.photoID, sharp.id)
    }

    func testEvidenceMinimumsAndSameBurstSupport() throws {
        var first = photo("1", species: ["远鸟", "远鸟"], pixels: 120)
        first.result?.birds?[0].detectionScore = 0.55
        first.result?.birds?[1].detectionScore = 0.65
        let single = BirdBatch(photos: [first])
        let filtered = DaySummary(batches: [single], date: day, qualities: measurements)
        XCTAssertTrue(filtered.groups.isEmpty)
        XCTAssertEqual(filtered.pending.first?.ranked.map(\.reviewReason), [.isolated, .isolated])
        let second = photo("2", species: ["远鸟"], pixels: 125)
        XCTAssertTrue(groups([single, BirdBatch(photos: [second])]).isEmpty)
        let pair = BirdBatch(photos: [first, second])
        XCTAssertEqual(groups([pair]).first?.ranked.count, 3)
        XCTAssertEqual(pair.displayTitle(qualities: measurements), "远鸟")
        XCTAssertEqual(single.displayTitle(qualities: measurements), "待核对")
    }

    func testEachWeakSignalIsHeldBackAndNeverUsedForExport() throws {
        var falseBird = photo("a", species: ["树枝"], pixels: 1000)
        falseBird.result?.birds?[0].detectionScore = 0.3
        var hidden = photo("b", species: ["遮挡"], pixels: 1000)
        hidden.result?.birds?[0].candidates[0].score = 0.49
        let tiny = photo("c", species: ["小点"], pixels: 60)
        let soft = photo("d", species: ["模糊"], pixels: 600, focus: 0.05)
        let clear = photo("e", species: ["白鹭"], pixels: 180)
        var poor = photo("f", species: ["白鹭"], pixels: 1200)
        poor.result?.birds?[0].detectionScore = 0.26
        let batch = BirdBatch(photos: [falseBird, hidden, tiny, soft, clear, poor])
        let result = DaySummary(batches: [batch], date: day, qualities: measurements)
        XCTAssertEqual(result.pending.map(\.best.reviewReason), [.detection, .classification, .small, .blurry])
        XCTAssertEqual(result.groups.map(\.best.item.name), ["白鹭"])
        XCTAssertEqual(result.groups.first?.ranked.map(\.id.photoID), [clear.id])
        XCTAssertEqual(batch.displayTitle(qualities: measurements), "白鹭")
        XCTAssertEqual(BirdShareConfiguration(date: day, title: "", batches: [batch],
                        summaryItems: result.groups.map(\.best.item)).selections.map(\.filename), ["e"])
    }

    func testTitleCombinesDistinctSpeciesAndManualCorrectionStaysOnItsTarget() throws {
        var multi = photo("a", species: ["白鹭", "错名"], pixels: 300)
        multi.result?.birds?[1].detectionScore = 0.26
        let other = photo("b", species: ["翠鸟"], pixels: 500)
        let repeatBird = photo("c", species: ["白鹭"], pixels: 200)
        var batch = BirdBatch(photos: [repeatBird, multi, other])
        XCTAssertEqual(batch.displayTitle, "白鹭+翠鸟")
        batch.confirmedSpecies = Candidate.entered("苍鹭", matching: [])
        batch.confirmedSpeciesPhotoID = multi.id
        batch.confirmedSpeciesBirdID = "bird-2"
        XCTAssertEqual(batch.displayTitle, "苍鹭+白鹭+翠鸟")
        XCTAssertEqual(groups([batch]).map(\.best.item.name), ["白鹭", "苍鹭", "翠鸟"])
        XCTAssertEqual(batch.selectedCandidate(for: other)?.chineseName, "翠鸟")
    }

    func testManualNameAndExactExistingPickSurviveFilterWithoutAdmittingOtherBoxes() throws {
        var tiny = photo("a", species: ["远鸟"], pixels: 60)
        let second = photo("b", species: ["远鸟"], pixels: 65)
        var batch = BirdBatch(photos: [tiny, second])
        let pending = try XCTUnwrap(DaySummary(batches: [batch], date: day, qualities: measurements).pending.first)
        let pin = try XCTUnwrap(pending.choice(for: BirdTarget(photoID: tiny.id, box: box)))
        let result = DaySummary(batches: [batch], date: day, qualities: measurements, choices: [pending.id: pin])
        XCTAssertEqual(result.groups.first?.ranked.map(\.id.photoID), [tiny.id])
        XCTAssertTrue(result.pending.isEmpty)
        XCTAssertEqual(batch.displayTitle(qualities: measurements), "待核对")
        tiny.result?.birds?[0].candidates = []
        batch = BirdBatch(photos: [tiny])
        XCTAssertTrue(groups([batch]).isEmpty)
        batch.confirmedSpecies = Candidate.entered("白鹭", matching: [])
        batch.confirmedSpeciesPhotoID = tiny.id
        batch.confirmedSpeciesBirdID = "bird-1"
        XCTAssertEqual(groups([batch]).first?.best.item.name, "白鹭")
    }

    func testTwoManualNamesPersistOnDifferentBoxesWithoutChangingTheRepresentative() throws {
        let multi = photo("multi", species: ["误判一", "误判二"], pixels: 70)
        let single = photo("single", species: ["翠鸟"], pixels: 300)
        var batch = BirdBatch(photos: [multi, single])
        let birds = try XCTUnwrap(multi.result?.birds)
        batch.confirmedPhotoID = multi.id
        batch.confirmedPhotoBirdID = birds[1].id
        batch.confirmName(Candidate("白鹭", score: 0), photo: multi, bird: birds[0])
        batch.confirmName(Candidate("苍鹭", score: 0), photo: multi, bird: birds[1])
        let saved = try JSONDecoder().decode(BirdBatch.self, from: JSONEncoder().encode(batch))
        XCTAssertEqual(saved.displayTitle(qualities: measurements), "白鹭+苍鹭+翠鸟")
        XCTAssertEqual(saved.preferredBird(for: multi)?.id, birds[1].id)
        XCTAssertEqual(saved.selectedCandidate(for: multi, birdID: birds[1].id)?.id, "苍鹭")
        XCTAssertEqual(saved.displayCandidates(for: multi, birdID: birds[0].id).last?.id, "白鹭")
        XCTAssertEqual(groups([saved]).map(\.best.item.name), ["白鹭", "苍鹭", "翠鸟"])
        batch.confirmName(Candidate("普通翠鸟", score: 0), photo: single, bird: single.result?.birds?.first)
        XCTAssertEqual(groups([batch]).map(\.best.item.name), ["白鹭", "苍鹭", "普通翠鸟"])
        var moved = multi
        moved.result?.birds?[1].box = BirdBox(x: 0, y: 0, width: 1, height: 1)
        XCTAssertNotEqual(batch.selectedCandidate(for: moved, birdID: birds[1].id)?.id, "苍鹭")
    }

    func testSummaryCorrectionMergesRanksAndKeepsDestinationPick() throws {
        let flock = photo("flock", species: ["误判", "苍鹭"], pixels: 400)
        let close = photo("close", species: ["误判"], pixels: 600)
        let distant = photo("distant", species: ["白鹭"], pixels: 230)
        var batch = BirdBatch(photos: [flock, distant])
        batch.confirmedPhotoID = flock.id
        batch.confirmedPhotoBirdID = "bird-2"
        let before = [batch, BirdBatch(photos: [close])]
        let summary = DaySummary(batches: before, date: day, qualities: measurements)
        let source = try XCTUnwrap(summary.groups.first { $0.id == "误判" })
        let destination = try XCTUnwrap(summary.groups.first { $0.id == "白鹭" })
        let name = try XCTUnwrap(destination.best.item.species)
        let sourcePin = try XCTUnwrap(source.choice(for: source.best.id))
        let destPin = try XCTUnwrap(destination.choice(for: destination.best.id))
        let picks = summary.choicesAfterRenaming(source, to: name, choices: [source.id: sourcePin, destination.id: destPin])
        XCTAssertNil(picks[source.id])
        let corrected = try XCTUnwrap(source.correcting(to: name, on: day, in: before))
        let after = groups(corrected)
        XCTAssertEqual(after.map(\.id), ["白鹭", "苍鹭"])
        XCTAssertEqual(after[0].ranked.map(\.id.photoID), [close.id, flock.id, distant.id])
        XCTAssertEqual(after[0].selected(nil).id, source.best.id)
        XCTAssertEqual(after[0].selected(picks[destination.id]).id, destPin.target)
        XCTAssertTrue(after[0].betterPhotos(than: picks[destination.id]).isEmpty)
        XCTAssertEqual(corrected[0].displayTitle, "白鹭+苍鹭")
        XCTAssertEqual(corrected[0].preferredBird(for: flock)?.id, "bird-2")
        XCTAssertEqual(after[0].best.item.species?.score, 0)
        XCTAssertEqual(after[0].best.item.photo.result?.birds?.first?.candidates.first?.id, "误判")
        let transferred = summary.choicesAfterRenaming(source, to: name, choices: [source.id: sourcePin])
        XCTAssertEqual(transferred[destination.id]?.target, sourcePin.target)
        let newName = try XCTUnwrap(Candidate.entered("自定鸟", matching: []))
        let renamed = try XCTUnwrap(after[0].correcting(to: newName, on: day, in: corrected))
        XCTAssertEqual(groups(renamed)[0].ranked.count, 3)
        XCTAssertEqual(groups(renamed)[0].best.item.name, "自定鸟")
    }

    func testSummaryCorrectionIsLimitedToVisibleCropsAndRejectsStaleTargets() throws {
        let first = photo("first", species: ["A"], pixels: 390)
        let hidden = photo("tiny", species: ["A"], pixels: 50)
        var other = photo("other", species: ["A"], pixels: 400)
        other.result?.capturedAt = "2000-01-03T08:00:00"
        var batch = BirdBatch(photos: [first, hidden, other])
        let source = try XCTUnwrap(groups([batch]).first)
        let new = photo("new", species: ["A"], pixels: 700)
        batch.photos.append(new)
        let name = Candidate("B", score: 0)
        var corrected = try XCTUnwrap(source.correcting(to: name, on: day, in: [batch])?.first)
        XCTAssertEqual(corrected.selectedCandidate(for: first)?.id, "B")
        for shot in [hidden, other, new] { XCTAssertEqual(corrected.selectedCandidate(for: shot)?.id, "A") }
        XCTAssertNil(source.correcting(to: name, on: day, in: [corrected]))
        corrected.confirmName(Candidate("C", score: 0), photo: first, bird: first.result?.birds?.first)
        XCTAssertEqual(corrected.selectedCandidate(for: first)?.id, "C")
        XCTAssertNil(source.correcting(to: name, on: nil, in: [batch]))
        batch.photos[0].result?.birds?[0].box = secondBox
        XCTAssertNil(source.correcting(to: name, on: day, in: [batch]))
    }

    func testSummaryCorrectsPreviousManualDecisionWithoutChangingOtherBirds() throws {
        let flock = photo("flock", species: ["A", "B"], pixels: 180)
        var batch = BirdBatch(photos: [flock])
        let birds = try XCTUnwrap(flock.result?.birds)
        batch.confirmName(Candidate("X", score: 0), photo: flock, bird: birds[0])
        batch.confirmName(Candidate("Y", score: 0), photo: flock, bird: birds[1])
        let source = try XCTUnwrap(groups([batch]).first)
        let corrected = try XCTUnwrap(source.correcting(to: Candidate("Z", score: 0), on: day, in: [batch])?.first)
        XCTAssertEqual(corrected.displayTitle, "Z+Y")
        XCTAssertEqual(corrected.confirmedSpeciesBirdID, birds[0].id)
        XCTAssertEqual(corrected.confirmedSpecies?.id, "Z")
    }
}
