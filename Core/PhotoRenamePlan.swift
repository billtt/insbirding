#if os(macOS)
import Foundation
import Darwin

/// Building the plan reads metadata only. Recognition and previews use readPhoto on demand.
public struct PhotoRenamePlan: Sendable {
    public enum Status: String, Sendable {
        case ready = "匹配"
        case virtualCopy = "虚拟副本"
        case unmatched = "未匹配"
        case alreadyNamed = "已命名"
        case ambiguous = "鸟名冲突"
        case occupied = "目标已存在"
        case tooLong = "文件名过长"
        case unavailable = "无法读取"
        case identified = "已识别"
        case manual = "已修改"
        case review = "待核对"
        case noBird = "未检测到鸟"
        case failed = "识别失败"
    }

    fileprivate struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let bytes: off_t
        let seconds: Int
        let nanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            bytes = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public var id: String { original }
        public let original: String
        public let proposed: String?
        public let status: Status
        public var canRename: Bool {
            proposed != nil && [.ready, .virtualCopy, .identified, .manual, .review].contains(status)
        }
        public var canEdit: Bool { identity != nil && status != .alreadyNamed }
        public var prefix: String? { proposed.map { String($0.dropLast(original.count + 1)) } }
        public func sameFile(as other: Row) -> Bool {
            identity != nil && identity == other.identity && original == other.original
        }
        fileprivate let identity: Identity?
    }

    public let folder: URL
    public let rows: [Row]
    private let existing: Set<String>
    public var eligible: Set<String> { Set(rows.lazy.filter(\.canRename).map(\.id)) }
    private static let extensions: Set<String> = [
        "jpg", "jpeg", "jpe", "tif", "tiff", "png", "heic", "heif", "avif", "webp", "jxl", "psd"
    ]

    private static func openFolder(_ folder: URL) throws -> Int32 {
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return fd
    }

    public init(folder: URL, catalog: PhotoNameCatalog? = nil, knownNames: Set<String> = []) throws {
        self.folder = folder
        let fd = try Self.openFolder(folder)
        defer { close(fd) }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        existing = Set(files.map { $0.lowercased() })
        var occupied = existing
        var preview: [Row] = []
        for filename in files.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            guard !filename.hasPrefix("."), Self.extensions.contains((filename as NSString).pathExtension.lowercased()) else { continue }
            var info = stat()
            guard fstatat(fd, filename, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                preview.append(Row(original: filename, proposed: nil, status: .unavailable, identity: nil))
                continue
            }
            guard info.st_mode & S_IFMT == S_IFREG else { continue }
            var proposed: String?
            let status: Status
            let match = catalog?.match(filename) ??
                (BirdFilename.alreadyNamed(filename, knownNames: knownNames) ? .alreadyNamed : .unmatched)
            switch match {
            case .unmatched: status = .unmatched
            case .alreadyNamed: status = .alreadyNamed
            case .ambiguous: status = .ambiguous
            case let .named(name, copy):
                let target = name + "_" + filename
                proposed = target
                if target.utf8.count > 255 { status = .tooLong }
                else if !occupied.insert(target.lowercased()).inserted { status = .occupied }
                else { status = copy ? .virtualCopy : .ready }
            }
            preview.append(Row(original: filename, proposed: proposed, status: status, identity: Identity(info)))
        }
        rows = preview
    }

    private init(folder: URL, rows: [Row], existing: Set<String> = []) {
        self.folder = folder
        self.rows = rows
        self.existing = existing
    }

    /// Bind recognition to the previewed file. Do not follow a replacement
    /// symlink or reuse results for another export with the same filename.
    public func readPhoto(_ row: Row) throws -> Data {
        let directory = try Self.openFolder(folder)
        defer { close(directory) }
        let fd = openat(directory, row.original, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        func verify() throws {
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  Identity(info) == row.identity else { throw CocoaError(.fileReadUnknown) }
        }
        try verify()
        let contents = try handle.readToEnd() ?? Data()
        try verify()
        return contents
    }

    /// Recompute proposals without refreshing file identities or re-running the models.
    public func applying(reviews: [String: PhotoRecognitionReview], edits: [String: String]) -> Self {
        var occupied = existing
        let updated = rows.map { row -> Row in
            guard row.canEdit else { return row }
            var prefix = row.prefix
            var status = row.status
            if let edit = edits[row.id] {
                prefix = BirdFilename.prefix(edit)
                status = prefix == nil ? .review : .manual
            } else if let review = reviews[row.id] {
                if review.error != nil {
                    prefix = nil
                    status = .failed
                } else if review.birds.isEmpty {
                    prefix = nil
                    status = .noBird
                } else if let accepted = review.prefix {
                    prefix = accepted
                    status = .identified
                } else {
                    // Keep the warning separate from whether we have a usable filename.
                    prefix = review.best.flatMap { BirdFilename.prefix($0.chineseName) }
                    status = .review
                }
            }
            let proposed = prefix.map { $0 + "_" + row.original }
            if let proposed {
                if proposed.utf8.count > 255 { status = .tooLong }
                else if !occupied.insert(proposed.lowercased()).inserted { status = .occupied }
            }
            return Row(original: row.original, proposed: proposed, status: status, identity: row.identity)
        }
        return Self(folder: folder, rows: updated, existing: existing)
    }

    public struct Outcome: Sendable {
        public let undo: PhotoRenamePlan
        public let failures: [String]
        public var count: Int { undo.rows.count }
    }

    public func remaining(after result: Outcome) -> PhotoRenamePlan {
        let finished = Set(result.undo.rows.compactMap(\.proposed))
        return PhotoRenamePlan(folder: folder, rows: rows.filter { !finished.contains($0.id) })
    }

    /// A reverse plan is made only for successful operations. Both directions
    /// check the previewed file and use an atomic no-replace rename in one folder.
    public func perform(selected: Set<String>) throws -> Outcome {
        let fd = try Self.openFolder(folder)
        defer { close(fd) }
        var reversed: [Row] = [], failures: [String] = []
        for row in rows where row.canRename && selected.contains(row.id) {
            guard let target = row.proposed, let identity = row.identity else { continue }
            var info = stat()
            guard fstatat(fd, row.original, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & S_IFMT == S_IFREG, Identity(info) == identity else {
                failures.append("\(row.original)  文件已变动或无法访问")
                continue
            }
            guard renameatx_np(fd, row.original, fd, target, UInt32(RENAME_EXCL)) == 0 else {
                let code = errno
                let reason = code == EEXIST ? "目标已存在" : String(cString: strerror(code))
                failures.append("\(row.original)  \(reason)")
                continue
            }
            reversed.append(Row(original: target, proposed: row.original, status: .ready, identity: identity))
        }
        return Outcome(undo: PhotoRenamePlan(folder: folder, rows: reversed), failures: failures)
    }
}
#endif
