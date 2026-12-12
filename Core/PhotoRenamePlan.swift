#if os(macOS)
import Foundation
import Darwin

/// A preview only reads directory entries and file metadata, never photo contents.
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

    public struct Row: Identifiable, Sendable {
        public var id: String { original }
        public let original: String
        public let proposed: String?
        public let status: Status
        public var canRename: Bool { status == .ready || status == .virtualCopy }
        fileprivate let identity: Identity?
    }

    public let folder: URL
    public let rows: [Row]
    public var eligible: Set<String> { Set(rows.lazy.filter(\.canRename).map(\.id)) }
    private static let extensions: Set<String> = [
        "jpg", "jpeg", "jpe", "tif", "tiff", "png", "heic", "heif", "avif", "webp", "jxl", "psd"
    ]

    private static func openFolder(_ folder: URL) throws -> Int32 {
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return fd
    }

    public init(folder: URL, catalog: PhotoNameCatalog) throws {
        self.folder = folder
        let fd = try Self.openFolder(folder)
        defer { close(fd) }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        var occupied = Set(files.map { $0.lowercased() })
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
            switch catalog.match(filename) {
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

    private init(folder: URL, rows: [Row]) {
        self.folder = folder
        self.rows = rows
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
