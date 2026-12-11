import XCTest
@testable import InsBirdingCore

final class ModelAssetsTests: XCTestCase {
    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func manifest() throws -> ModelAssetManifest {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try .read(root.appendingPathComponent("App/Resources/model-manifest.json"))
    }
    func testPinnedManifestRejectsPathOriginSizeAndHashChanges() throws {
        let original = try manifest()
        XCTAssertEqual(original.files.count, 7)
        var changed = original; changed.files[0].path = "../Photos/picture.jpg"
        XCTAssertThrowsError(try changed.validate())
        changed = original; changed.files[0].asset = "../file"
        XCTAssertThrowsError(try changed.validate())
        changed = original; changed.baseURL = "http://example.com/"
        XCTAssertThrowsError(try changed.validate())
        changed = original; changed.totalBytes += 1
        XCTAssertThrowsError(try changed.validate())
        changed = original; changed.files[0].sha256 = "invalid"
        XCTAssertThrowsError(try changed.validate())
        changed = original; changed.files[1].asset = changed.files[0].asset
        XCTAssertThrowsError(try changed.validate())
    }
    func testStreamingHashRejectsTruncationCorruptionAndLinks() throws {
        let root = try temporary(), file = root.appendingPathComponent("asset")
        try Data("abc".utf8).write(to: file)
        var item = try manifest().files[0]
        item.bytes = 3; item.sha256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        XCTAssertNoThrow(try ModelAssetIntegrity.verify(file, file: item))
        try Data("abd".utf8).write(to: file)
        XCTAssertThrowsError(try ModelAssetIntegrity.verify(file, file: item))
        try Data("ab".utf8).write(to: file)
        XCTAssertThrowsError(try ModelAssetIntegrity.verify(file, file: item))
        try Data("abc".utf8).write(to: file)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try ModelAssetIntegrity.verify(link, file: item))
    }
    private func stage(in root: URL) throws -> URL {
        let stage = root.appendingPathComponent("stage-" + UUID().uuidString)
        for name in ModelAssetManifest.packages {
            try FileManager.default.createDirectory(at: stage.appendingPathComponent("Models/" + name + ".mlmodelc"), withIntermediateDirectories: true)
        }
        try Data("[]".utf8).write(to: stage.appendingPathComponent("Models/bird_labels.json"))
        return stage
    }
    func testActivationRetainsPreviousInstallationAndUserFiles() throws {
        let root = try temporary(), storage = ModelInstallStorage(root: root.appendingPathComponent("model-only"))
        let photos = root.appendingPathComponent("Photos"), records = root.appendingPathComponent("records.json")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data([1,2,3]).write(to: photos.appendingPathComponent("photo.jpg"))
        try Data("keep decisions".utf8).write(to: records)
        let first = try storage.activate(stage: stage(in: root), version: "models-v1")
        XCTAssertEqual(storage.currentModels, first)
        XCTAssertThrowsError(try storage.activate(stage: root.appendingPathComponent("incomplete"), version: "models-v2"))
        XCTAssertEqual(storage.currentModels, first)
        let second = try storage.activate(stage: stage(in: root), version: "models-v2")
        XCTAssertEqual(storage.currentModels, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: photos.appendingPathComponent("photo.jpg")), Data([1,2,3]))
        XCTAssertEqual(try Data(contentsOf: records), Data("keep decisions".utf8))
    }
    func testFailedPointerWriteDoesNotLeaveActiveInstallation() throws {
        let root = try temporary(), storage = ModelInstallStorage(root: root)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("current.json"), withIntermediateDirectories: false)
        XCTAssertThrowsError(try storage.activate(stage: stage(in: root), version: "models-v1"))
        XCTAssertNil(storage.currentModels)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("installed").path), [])
    }
    func testReceiptCannotEscapeModelDirectory() throws {
        let root = try temporary(), storage = ModelInstallStorage(root: root)
        try Data(#"{"version":"models-v1","directory":"../../Photos"}"#.utf8).write(to: root.appendingPathComponent("current.json"))
        XCTAssertNil(storage.currentModels)
    }
}
