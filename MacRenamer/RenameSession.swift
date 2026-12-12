import AppKit
import InsBirdingCore
import Observation
import UniformTypeIdentifiers

@MainActor @Observable
final class RenameSession {
    enum Mode { case local, records }
    private(set) var mode = Mode.local
    private(set) var modelsReady = ModelInstallStorage.complete(ModelLocations.models)
    private(set) var message = ""
    private(set) var fraction: Double?
    private(set) var reviews: [String: PhotoRecognitionReview] = [:]
    private let recognizer = LocalPhotoRecognizer()
    private let installer = ModelInstaller()
    private var inventory: PhotoRenamePlan?
    private var edits: [String: (source: PhotoRenamePlan.Row, name: String)] = [:]
    private var task: Task<Void, Never>?
    var cancellable: Bool { task != nil }
    private(set) var recordURL: URL?
    private(set) var folder: URL?
    private(set) var catalog: PhotoNameCatalog?
    private(set) var plan: PhotoRenamePlan?
    private(set) var undoPlan: PhotoRenamePlan?
    private(set) var busy = false
    private(set) var notice: String?
    var selected = Set<String>()
    var problem: String?

    func switchMode(_ value: Mode) {
        guard !busy, value != mode else { return }
        mode = value
        edits.removeAll()
        refresh()
    }

    func choose(folder: Bool) {
        let panel = NSOpenPanel()
        panel.title = folder ? "选择照片文件夹" : "选择 InsBirding 的 JSON 记录"
        panel.prompt = "选择"
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        panel.allowsMultipleSelection = false
        if !folder { panel.allowedContentTypes = [.json] }
        if panel.runModal() == .OK, let url = panel.url { _ = receive([url]) }
    }

    func receive(_ urls: [URL]) -> Bool {
        guard !busy else { return false }
        var records: [URL] = [], folders: [URL] = []
        for url in urls where url.isFileURL {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                folders.append(url)
            } else if url.pathExtension.lowercased() == "json" {
                records.append(url)
            }
        }
        guard records.count <= 1, folders.count <= 1, records.count + folders.count == urls.count else {
            problem = "请拖入一份 JSON 记录、一个照片文件夹，或将这两项一起拖入。"
            return false
        }
        if let url = records.first {
            mode = .records
            recordURL = url
            edits.removeAll()
        }
        if let url = folders.first {
            if url != folder { edits.removeAll() }
            folder = url
        }
        refresh()
        return true
    }

    func cancel() {
        task?.cancel()
        message = "正在停止…"
    }

    func refresh(install: Bool = false) {
        guard !busy else { return }
        notice = nil
        plan = nil
        inventory = nil
        catalog = nil
        reviews = [:]
        selected.removeAll()
        guard mode == .records ? recordURL != nil : modelsReady || install else { return }
        busy = true
        fraction = nil
        message = "正在准备…"
        task = Task {
            defer { busy = false; task = nil; fraction = nil }
            do {
                if mode == .records, let recordURL {
                    message = "正在读取手机记录…"
                    catalog = try await Task.detached(priority: .userInitiated) {
                        try PhotoNameCatalog(data: Data(contentsOf: recordURL))
                    }.value
                } else if !modelsReady {
                    let manifest = try ModelLocations.manifest()
                    let source = ModelLocations.bundledSources(manifest)
                    try await installer.install(manifest: manifest, bundledSources: source) { status in
                        Task { @MainActor in
                            guard self.busy, !self.modelsReady else { return }
                            self.message = status.detail
                            self.fraction = status.phase == .compiling ? nil : Double(status.completed) / Double(status.total)
                        }
                    }
                    modelsReady = ModelInstallStorage.complete(ModelLocations.models)
                    guard modelsReady else { throw ModelAssetError.invalidInstallation }
                }
                try Task.checkCancellation()
                try await preview()
            } catch is CancellationError {
                notice = "已停止，点刷新可继续"
            } catch { problem = error.localizedDescription }
        }
    }

    private func preview() async throws {
        plan = nil
        selected.removeAll()
        guard let folder else { return }
        fraction = nil
        if mode == .local {
            guard modelsReady else { return }
            message = "正在加载本机模型…"
            let result = try await recognizer.scan(folder: folder) { [weak self] index, count, filename in
                self?.message = "识别 \(index + 1) / \(count)  ·  \(filename)"
                self?.fraction = Double(index) / Double(count)
            }
            inventory = result.inventory
            reviews = result.reviews
        } else if let catalog {
            inventory = try await Task.detached(priority: .userInitiated) {
                try PhotoRenamePlan(folder: folder, catalog: catalog)
            }.value
        } else { return }
        try Task.checkCancellation()
        rebuild()
        selected = plan?.eligible ?? []
    }

    func edit(_ row: PhotoRenamePlan.Row, to text: String?) {
        guard row.canEdit, !busy else { return }
        if let text {
            guard let prefix = BirdFilename.prefix(text) else { return }
            edits[row.id] = (row, prefix)
        } else { edits[row.id] = nil }
        rebuild()
        if plan?.eligible.contains(row.id) == true { selected.insert(row.id) }
        else { selected.remove(row.id) }
    }

    private func rebuild() {
        guard let inventory else { return }
        var valid: [String: String] = [:]
        for row in inventory.rows {
            if let edit = edits[row.id], edit.source.sameFile(as: row) { valid[row.id] = edit.name }
        }
        plan = inventory.applying(reviews: reviews, edits: valid)
    }

    func apply(undo: Bool) {
        guard !busy, let action = undo ? undoPlan : plan else { return }
        message = undo ? "正在还原文件名…" : "正在重命名…"
        let ids = undo ? action.eligible : selected
        guard !ids.isEmpty else { return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try action.perform(selected: ids)
                }.value
                if undo {
                    if result.failures.isEmpty { undoPlan = nil }
                    else { undoPlan = action.remaining(after: result) }
                } else if result.count > 0 {
                    undoPlan = result.undo
                }
                notice = undo ? "已还原 \(result.count) 张照片" : "已重命名 \(result.count) 张照片"
                if !result.failures.isEmpty {
                    notice = (notice ?? "") + "，跳过 \(result.failures.count) 张"
                    problem = result.failures.prefix(8).joined(separator: "\n")
                    if result.failures.count > 8 { problem?.append("\n另有 \(result.failures.count - 8) 张未处理。") }
                }
                if folder == action.folder {
                    try await preview()
                    if !undo { selected.formIntersection(ids) }
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
