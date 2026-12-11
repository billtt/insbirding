import Foundation

/// A file-backed download. URLSession owns the large transfer; memory stays bounded.
final class ModelFileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let resumeURL: URL
    private let range: Range<Int64>?
    private let progress: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    private var session: URLSession?
    private var cancelled = false
    private var result: Result<URL, Error>?

    init(destination: URL, range: Range<Int64>? = nil, progress: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination
        self.range = range
        resumeURL = destination.appendingPathExtension("resume")
        self.progress = progress
    }
    func download(_ url: URL) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                guard !cancelled else { lock.unlock(); continuation.resume(throwing: CancellationError()); return }
                self.continuation = continuation
                let configuration = URLSessionConfiguration.default
                configuration.timeoutIntervalForRequest = 60
                configuration.timeoutIntervalForResource = 7200
                configuration.waitsForConnectivity = true
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                self.session = session
                let download: URLSessionDownloadTask
                if let range {
                    var request = URLRequest(url: url)
                    request.setValue("bytes=\(range.lowerBound)-\(range.upperBound-1)", forHTTPHeaderField: "Range")
                    download = session.downloadTask(with: request)
                } else if let data = try? Data(contentsOf: resumeURL) { download = session.downloadTask(withResumeData: data) }
                else { download = session.downloadTask(with: url) }
                task = download
                lock.unlock()
                download.resume()
            }
        } onCancel: { self.cancel() }
    }
    private func cancel() {
        lock.lock(); cancelled = true; let task = task; lock.unlock()
        if range != nil { task?.cancel(); return }
        task?.cancel(byProducingResumeData: { [resumeURL] data in
            if let data { try? data.write(to: resumeURL, options: .atomic) }
        })
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if let range, let response = downloadTask.response as? HTTPURLResponse {
            let expected = "bytes \(range.lowerBound)-\(range.upperBound-1)/"
            if response.statusCode != 206 || !(response.value(forHTTPHeaderField: "Content-Range")?.hasPrefix(expected) ?? false) {
                lock.lock(); result = .failure(URLError(.badServerResponse)); lock.unlock()
                downloadTask.cancel(); return
            }
        }
        progress(totalBytesWritten)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response as? HTTPURLResponse, [200, 206].contains(response.statusCode) else {
                throw NSError(domain: "ModelDownload", code: 1, userInfo: [NSLocalizedDescriptionKey: "模型下载服务器暂时不可用，请稍后重试。"])
            }
            if let range {
                let expected = "bytes \(range.lowerBound)-\(range.upperBound-1)/"
                guard response.statusCode == 206, response.value(forHTTPHeaderField: "Content-Range")?.hasPrefix(expected) == true else {
                    throw URLError(.badServerResponse)
                }
            }
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.moveItem(at: location, to: destination)
            lock.lock(); result = .success(destination); lock.unlock()
        } catch { lock.lock(); result = .failure(error); lock.unlock() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let continuation = continuation; self.continuation = nil
        let cancelled = cancelled
        let outcome = result
        self.task = nil; self.session = nil
        lock.unlock()
        if range == nil, let data = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? data.write(to: resumeURL, options: .atomic)
        }
        if error == nil { try? FileManager.default.removeItem(at: resumeURL) }
        session.finishTasksAndInvalidate()
        if cancelled { continuation?.resume(throwing: CancellationError()) }
        else if case .failure(let failure) = outcome { continuation?.resume(throwing: failure) }
        else if let error { continuation?.resume(throwing: error) }
        else { continuation?.resume(with: outcome ?? .failure(URLError(.unknown))) }
    }
}

private final class ChunkProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [Int: Int64] = [:]
    private let callback: @Sendable (Int64) -> Void
    init(callback: @escaping @Sendable (Int64) -> Void) { self.callback = callback }
    func set(_ index: Int, _ count: Int64) {
        lock.lock(); bytes[index] = count; let total = bytes.values.reduce(0, +); lock.unlock()
        callback(total)
    }
}

/// Completed chunks survive cancellation. The installer verifies the assembled file's pinned SHA-256.
enum ParallelModelDownload {
    static func download(_ url: URL, bytes: Int64, destination: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let fm = FileManager.default
        let folder = destination.appendingPathExtension("chunks")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let chunkSize: Int64 = 8 * 1024 * 1024
        let count = Int((bytes + chunkSize - 1) / chunkSize)
        let tracker = ChunkProgress(callback: progress)
        @Sendable func transfer(_ index: Int) async throws {
            let start = Int64(index) * chunkSize, end = min(bytes, start + chunkSize)
            let target = folder.appendingPathComponent(String(index))
            if let size = try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize, Int64(size) == end-start {
                tracker.set(index, end-start); return
            }
            _ = try await ModelFileDownload(destination: target, range: start..<end) { value in
                tracker.set(index, min(value, end-start))
            }.download(url)
            guard let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize, Int64(size) == end-start else {
                throw URLError(.cannotDecodeContentData)
            }
            tracker.set(index, end-start)
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = 0
            for index in 0..<min(count, 8) { group.addTask { try await transfer(index) }; next += 1 }
            while try await group.next() != nil {
                try Task.checkCancellation()
                if next < count { let index = next; group.addTask { try await transfer(index) }; next += 1 }
            }
        }
        try Task.checkCancellation()
        try Data().write(to: destination)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        for index in 0..<count {
            let input = try FileHandle(forReadingFrom: folder.appendingPathComponent(String(index)))
            defer { try? input.close() }
            while let block = try input.read(upToCount: 1024 * 1024), !block.isEmpty {
                try Task.checkCancellation(); try output.write(contentsOf: block)
            }
        }
        try output.close()
        try fm.removeItem(at: folder)
    }
}
