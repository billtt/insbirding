import Foundation
import CoreML
import InsBirdingCore

struct InstallProgress: Sendable {
    enum Phase: Sendable { case downloading, verifying, compiling }
    var phase: Phase
    var completed: Int64
    var total: Int64
    var detail: String
}

enum ModelLocations {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("InsBirdingModels", isDirectory: true)
    }
    static var storage: ModelInstallStorage { ModelInstallStorage(root: root) }
    static var models: URL {
        #if os(macOS)
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("OfflineModels/Models"),
           ModelInstallStorage.complete(bundled) { return bundled }
        return storage.currentModels ?? root.appendingPathComponent("Models", isDirectory: true)
        #else
        return storage.currentModels ?? OnDeviceBioCLIP.assetFolder.appendingPathComponent("Models", isDirectory: true)
        #endif
    }
    static func manifest() throws -> ModelAssetManifest {
        guard let url = Bundle.main.url(forResource: "model-manifest", withExtension: "json") else {
            throw ModelAssetError.invalidManifest
        }
        return try .read(url)
    }
    static func bundledSources(_ manifest: ModelAssetManifest) -> URL? {
        guard let root = Bundle.main.url(forResource: "OfflineModels", withExtension: nil) else { return nil }
        let folder = root.appendingPathComponent(manifest.version, isDirectory: true)
        return manifest.files.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.path).path) } ? folder : nil
    }
}

actor ModelInstaller {
    typealias Compiler = @Sendable (URL) async throws -> URL
    typealias Validator = @Sendable (URL, Int) throws -> Void
    private let root: URL
    private let compile: Compiler
    private let validate: Validator
    private var installing = false
    init(root: URL = ModelLocations.root,
         compile: @escaping Compiler = { try await MLModel.compileModel(at: $0) },
         validate: @escaping Validator = { try ModelInstaller.validateModels($0, labelCount: $1) }) {
        self.root = root; self.compile = compile; self.validate = validate
    }
    func install(manifest: ModelAssetManifest, bundledSources: URL?,
                 progress: @escaping @Sendable (InstallProgress) -> Void) async throws {
        guard !installing else { return }
        installing = true; defer { installing = false }
        try manifest.validate()
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var backupRoot = root
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try backupRoot.setResourceValues(values)
        let available = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let available, available < manifest.requiredFreeBytes {
            throw NSError(domain: "ModelInstaller", code: 1, userInfo: [NSLocalizedDescriptionKey: "安装模型需要约 4.5 GB 可用空间，请清理一些空间后重试。"])
        }
        let cache = root.appendingPathComponent("downloads/" + manifest.version, isDirectory: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        var complete: Int64 = 0
        for file in manifest.files {
            try Task.checkCancellation()
            let destination = cache.appendingPathComponent(file.path)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let base = complete
            progress(.init(phase: .verifying, completed: base, total: manifest.totalBytes, detail: "检查已下载的文件"))
            if (try? ModelAssetIntegrity.verify(destination, file: file)) == nil {
                try Task.checkCancellation()
                if let bundledSources {
                    let local = bundledSources.appendingPathComponent(file.path)
                    try ModelAssetIntegrity.verify(local, file: file)
                    if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
                    try fm.copyItem(at: local, to: destination)
                } else {
                    let partial = destination.appendingPathExtension("download")
                    let callback: @Sendable (Int64) -> Void = { bytes in
                        progress(.init(phase: .downloading, completed: base + min(bytes, file.bytes), total: manifest.totalBytes, detail: "正在下载模型"))
                    }
                    progress(.init(phase: .downloading, completed: base, total: manifest.totalBytes, detail: "正在连接 GitHub"))
                    if file.bytes > 32 * 1024 * 1024 {
                        try await ParallelModelDownload.download(manifest.url(for: file), bytes: file.bytes, destination: partial, progress: callback)
                    } else {
                        do {
                            _ = try await ModelFileDownload(destination: partial, progress: callback).download(manifest.url(for: file))
                        } catch {
                            try Task.checkCancellation()
                            // GitHub redirect URLs in resume data can expire. Retry once with a fresh URL.
                            let resume = partial.appendingPathExtension("resume")
                            guard fm.fileExists(atPath: resume.path) else { throw error }
                            try? fm.removeItem(at: resume)
                            _ = try await ModelFileDownload(destination: partial, progress: callback).download(manifest.url(for: file))
                        }
                    }
                    progress(.init(phase: .verifying, completed: base + file.bytes, total: manifest.totalBytes, detail: "正在校验下载文件"))
                    do { try ModelAssetIntegrity.verify(partial, file: file) }
                    catch { try? fm.removeItem(at: partial); throw error }
                    if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
                    try fm.moveItem(at: partial, to: destination)
                }
                try ModelAssetIntegrity.verify(destination, file: file)
            }
            complete += file.bytes
        }
        try Task.checkCancellation()
        let stage = root.appendingPathComponent("stage-" + UUID().uuidString, isDirectory: true)
        let models = stage.appendingPathComponent("Models", isDirectory: true)
        try fm.createDirectory(at: models, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        for name in ModelAssetManifest.packages {
            try Task.checkCancellation()
            progress(.init(phase: .compiling, completed: complete, total: manifest.totalBytes,
                           detail: name == "BioCLIPBirds" ? "正在准备鸟种识别模型" : "正在准备找鸟模型"))
            let compiled = try await compile(cache.appendingPathComponent(name + ".mlpackage"))
            defer { try? fm.removeItem(at: compiled) }
            try Task.checkCancellation()
            try fm.moveItem(at: compiled, to: models.appendingPathComponent(name + ".mlmodelc"))
        }
        try fm.copyItem(at: cache.appendingPathComponent("bird_labels.json"), to: models.appendingPathComponent("bird_labels.json"))
        progress(.init(phase: .compiling, completed: complete, total: manifest.totalBytes, detail: "正在检查模型兼容性"))
        try validate(models, manifest.labelCount)
        try Task.checkCancellation()
        try ModelInstallStorage(root: root).activate(stage: stage, version: manifest.version)
        try? fm.removeItem(at: cache)
    }
    nonisolated static func validateModels(_ folder: URL, labelCount: Int) throws {
        struct Label: Decodable { let scientificName: String; let chineseName: String; let englishName: String }
        let labels = try JSONDecoder().decode([Label].self, from: Data(contentsOf: folder.appendingPathComponent("bird_labels.json")))
        guard labels.count == labelCount, labels.allSatisfy({ !$0.scientificName.isEmpty }) else { throw ModelAssetError.invalidInstallation }
        try autoreleasepool {
            let config = MLModelConfiguration(); config.computeUnits = .cpuOnly
            let classifier = try MLModel(contentsOf: folder.appendingPathComponent("BioCLIPBirds.mlmodelc"), configuration: config)
            guard classifier.modelDescription.inputDescriptionsByName["pixels"]?.multiArrayConstraint?.shape.map(\.intValue) == [1,3,224,224],
                  classifier.modelDescription.outputDescriptionsByName["logits"]?.multiArrayConstraint?.shape.last?.intValue == labelCount else {
                throw ModelAssetError.invalidInstallation
            }
        }
        try autoreleasepool {
            let config = MLModelConfiguration(); config.computeUnits = .cpuOnly
            let detector = try MLModel(contentsOf: folder.appendingPathComponent("BirdDetector960.mlmodelc"), configuration: config)
            guard detector.modelDescription.inputDescriptionsByName["image"]?.imageConstraint?.pixelsWide == 960,
                  detector.modelDescription.outputDescriptionsByName.values.contains(where: { $0.multiArrayConstraint?.shape.last?.intValue == 6 }) else {
                throw ModelAssetError.invalidInstallation
            }
        }
    }
}
