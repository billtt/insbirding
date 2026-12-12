import AppKit
import InsBirdingCore
import Observation
import UniformTypeIdentifiers

@MainActor @Observable
final class RenameSession {
    private(set) var recordURL: URL?
    private(set) var folder: URL?
    private(set) var catalog: PhotoNameCatalog?
    private(set) var plan: PhotoRenamePlan?
    private(set) var undoPlan: PhotoRenamePlan?
    private(set) var busy = false
    private(set) var notice: String?
    var selected = Set<String>()
    var problem: String?

    func choose(folder: Bool) {
        let panel = NSOpenPanel()
        panel.title = folder ? "选择 Lightroom 导出文件夹" : "选择 InsBirding 的 JSON 记录"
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
        if let url = records.first { recordURL = url }
        if let url = folders.first { folder = url }
        refresh()
        return true
    }

    func refresh() {
        guard !busy, let recordURL else { return }
        busy = true
        notice = nil
        catalog = nil
        plan = nil
        selected.removeAll()
        Task {
            defer { busy = false }
            do {
                let names = try await Task.detached(priority: .userInitiated) {
                    try PhotoNameCatalog(data: Data(contentsOf: recordURL))
                }.value
                catalog = names
                try await preview()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func preview() async throws {
        plan = nil
        selected.removeAll()
        guard let folder, let catalog else { return }
        let result = try await Task.detached(priority: .userInitiated) {
            try PhotoRenamePlan(folder: folder, catalog: catalog)
        }.value
        plan = result
        selected = result.eligible
    }

    func apply(undo: Bool) {
        guard !busy, let action = undo ? undoPlan : plan else { return }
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
                if folder == action.folder { try await preview() }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
