import XCTest
import CryptoKit
import InsBirdingCore
@testable import InsBirding

final class ModelInstallerTests: XCTestCase {
    private func fixture() throws -> (URL, URL, ModelAssetManifest) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var manifest = try ModelLocations.manifest()
        for index in manifest.files.indices {
            let data = Data("synthetic asset \(index)".utf8)
            let file = source.appendingPathComponent(manifest.files[index].path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
            manifest.files[index].bytes = Int64(data.count)
            manifest.files[index].sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        manifest.totalBytes = manifest.files.reduce(0) { $0 + $1.bytes }
        return (root, source, manifest)
    }
    private func compiler(_ url: URL) async throws -> URL {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mlmodelc")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        return output
    }
    func testSuccessfulInstallUsesLocalSourcesAndLeavesRecordsUntouched() async throws {
        let (root, source, manifest) = try fixture()
        let records = root.appendingPathComponent("records.json")
        try Data("user decisions".utf8).write(to: records)
        let storage = root.appendingPathComponent("models-only")
        let installer = ModelInstaller(root: storage, compile: { try await self.compiler($0) }, validate: { _,_ in })
        try await installer.install(manifest: manifest, bundledSources: source) { _ in }
        XCTAssertNotNil(ModelInstallStorage(root: storage).currentModels)
        XCTAssertEqual(try Data(contentsOf: records), Data("user decisions".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.appendingPathComponent("downloads/" + manifest.version).path))
    }
    func testCorruptionStopsBeforeCompileAndActivation() async throws {
        let (root, source, manifest) = try fixture()
        try Data("corrupted".utf8).write(to: source.appendingPathComponent(manifest.files.last!.path))
        let installer = ModelInstaller(root: root.appendingPathComponent("install"), compile: { _ in
            XCTFail("Corrupt assets must not be compiled"); throw ModelAssetError.invalidInstallation
        }, validate: { _,_ in XCTFail("Must not activate corrupt assets") })
        do { try await installer.install(manifest: manifest, bundledSources: source) { _ in }; XCTFail("Expected failure") }
        catch { XCTAssertNil(ModelInstallStorage(root: root.appendingPathComponent("install")).currentModels) }
    }
    func testCompilerFailureKeepsExistingPointer() async throws {
        let (root, source, manifest) = try fixture()
        let storage = root.appendingPathComponent("install")
        let successful = ModelInstaller(root: storage, compile: { try await self.compiler($0) }, validate: { _,_ in })
        try await successful.install(manifest: manifest, bundledSources: source) { _ in }
        let previous = ModelInstallStorage(root: storage).currentModels
        let failed = ModelInstaller(root: storage, compile: { _ in throw ModelAssetError.invalidInstallation }, validate: { _,_ in })
        do { try await failed.install(manifest: manifest, bundledSources: source) { _ in }; XCTFail("Expected failure") }
        catch { XCTAssertEqual(ModelInstallStorage(root: storage).currentModels, previous) }
    }
    func testCancellationBeforeActivationLeavesNoPartialInstallation() async throws {
        let (root, source, manifest) = try fixture()
        let storage = root.appendingPathComponent("install")
        let installer = ModelInstaller(root: storage, compile: { _ in throw CancellationError() }, validate: { _,_ in })
        do { try await installer.install(manifest: manifest, bundledSources: source) { _ in }; XCTFail("Expected cancellation") }
        catch is CancellationError { XCTAssertNil(ModelInstallStorage(root: storage).currentModels) }
    }
}
