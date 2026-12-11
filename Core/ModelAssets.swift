import Foundation
import CryptoKit

public struct ModelAssetFile: Codable, Equatable, Sendable {
    public var path: String
    public var asset: String
    public var bytes: Int64
    public var sha256: String
}
public struct ModelAssetManifest: Codable, Sendable {
    public var schemaVersion: Int
    public var version: String
    public var baseURL: String
    public var totalBytes: Int64
    public var requiredFreeBytes: Int64
    public var labelCount: Int
    public var files: [ModelAssetFile]
    public static let packages = ["BioCLIPBirds", "BirdDetector960"]
    public static func read(_ url: URL) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try value.validate()
        return value
    }
    public func validate() throws {
        guard schemaVersion == 1, Self.safeComponent(version), files.count == 7,
              labelCount == 10785, requiredFreeBytes >= totalBytes, requiredFreeBytes <= 10_000_000_000,
              baseURL == "https://github.com/billtt/insbirding/releases/download/\(version)/" else {
            throw ModelAssetError.invalidManifest
        }
        var expected = Set(["bird_labels.json"])
        for name in Self.packages {
            for suffix in ["Manifest.json", "Data/com.apple.CoreML/model.mlmodel", "Data/com.apple.CoreML/weights/weight.bin"] {
                expected.insert("\(name).mlpackage/\(suffix)")
            }
        }
        guard Set(files.map(\.path)) == expected, Set(files.map(\.asset)).count == files.count,
              files.allSatisfy({ Self.safeComponent($0.asset) && $0.bytes > 0 && $0.bytes < 2_000_000_000 &&
                  $0.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil }),
              files.reduce(Int64(0), { $0 + $1.bytes }) == totalBytes else { throw ModelAssetError.invalidManifest }
    }
    public func url(for file: ModelAssetFile) -> URL { URL(string: baseURL + file.asset)! }
    public static func safeComponent(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && value.count < 180 &&
            value.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]*$", options: .regularExpression) != nil
    }
}
public enum ModelAssetError: LocalizedError {
    case invalidManifest, integrity(String), invalidInstallation
    public var errorDescription: String? {
        switch self {
        case .invalidManifest: return "模型下载清单无效，请更新 App 后重试。"
        case .integrity(let file): return "模型文件校验失败：\(file)。请重试下载。"
        case .invalidInstallation: return "模型安装不完整，请重新安装。"
        }
    }
}
public enum ModelAssetIntegrity {
    public static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    public static func verify(_ url: URL, file: ModelAssetFile) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              Int64(values.fileSize ?? -1) == file.bytes, try digest(url) == file.sha256 else {
            throw ModelAssetError.integrity(file.path)
        }
    }
}

/// Owns only a model-specific directory. Photos and records are never addressed here.
public struct ModelInstallStorage: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }
    private struct Receipt: Codable { var version: String; var directory: String }
    public static func complete(_ models: URL) -> Bool {
        let fm = FileManager.default
        return ModelAssetManifest.packages.allSatisfy { name in
            var directory: ObjCBool = false
            return fm.fileExists(atPath: models.appendingPathComponent(name + ".mlmodelc").path, isDirectory: &directory) && directory.boolValue
        } && fm.fileExists(atPath: models.appendingPathComponent("bird_labels.json").path)
    }
    public var currentModels: URL? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("current.json")),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              ModelAssetManifest.safeComponent(receipt.directory), ModelAssetManifest.safeComponent(receipt.version) else { return nil }
        let url = root.appendingPathComponent("installed/" + receipt.directory + "/Models", isDirectory: true)
        guard Self.complete(url) else { return nil }
        return url
    }
    /// Stage must contain validated Models. Publish the pointer only after the full move succeeds.
    @discardableResult public func activate(stage: URL, version: String) throws -> URL {
        guard ModelAssetManifest.safeComponent(version), Self.complete(stage.appendingPathComponent("Models")) else {
            throw ModelAssetError.invalidInstallation
        }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("installed"), withIntermediateDirectories: true)
        let name = version + "-" + UUID().uuidString
        let destination = root.appendingPathComponent("installed/" + name, isDirectory: true)
        try fm.moveItem(at: stage, to: destination)
        do {
            let receipt = Receipt(version: version, directory: name)
            try JSONEncoder().encode(receipt).write(to: root.appendingPathComponent("current.json"), options: .atomic)
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
        // The previous installation is retained for recovery; never clear the whole container.
        return destination.appendingPathComponent("Models", isDirectory: true)
    }
}
