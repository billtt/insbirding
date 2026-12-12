import ImageIO
import InsBirdingCore
import SwiftUI

/// Serialize ImageIO work and keep only a bounded in-memory cache of upright previews.
/// A filename alone isn't sufficient when Lightroom overwrites an export in place.
actor PhotoPreviews {
    static let shared = PhotoPreviews()

    private final class Entry {
        let row: PhotoRenamePlan.Row
        let image: CGImage
        init(row: PhotoRenamePlan.Row, image: CGImage) {
            self.row = row
            self.image = image
        }
    }

    private let cache = NSCache<NSURL, Entry>()
    private init() {
        cache.countLimit = 80
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    func load(_ plan: PhotoRenamePlan, row: PhotoRenamePlan.Row, detail: Bool = false) -> CGImage? {
        guard !Task.isCancelled, row.status != .unavailable else { return nil }
        let key = plan.folder.appendingPathComponent(row.original) as NSURL
        if !detail, let entry = cache.object(forKey: key), row.sameFile(as: entry.row) { return entry.image }
        return autoreleasepool {
            guard let data = try? plan.readPhoto(row), !Task.isCancelled,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return nil }
            cache.setObject(Entry(row: row, image: image), forKey: key, cost: image.bytesPerRow * image.height)
            return image
        }
    }
}

struct PhotoReviewCard: View {
    let plan: PhotoRenamePlan
    let row: PhotoRenamePlan.Row
    let review: PhotoRecognitionReview?
    let showBirds: Bool
    let accent: Color
    @Binding var selected: Bool
    let edit: () -> Void
    @State private var image: CGImage?
    @State private var failed = false
    private let ratio: CGFloat = 3.0 / 2

    private var title: String {
        if let prefix = row.prefix { return prefix }
        if row.status == .alreadyNamed { return String(row.original.prefix { $0 != "_" }) }
        if let best = review?.best { return "候选 · " + best.chineseName }
        return "未定鸟名"
    }

    private var statusColor: Color {
        if row.status == .review { return .orange }
        if row.canRename { return accent }
        return [.alreadyNamed, .unmatched].contains(row.status) ? .secondary : .orange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if row.canEdit {
                Button(action: edit) { thumbnail }
                    .buttonStyle(.plain)
                    .accessibilityLabel("核对 " + row.original)
                    .help("点击查看大图并修改鸟名")
            } else {
                thumbnail
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Toggle("选择 " + row.original, isOn: $selected)
                        .toggleStyle(.checkbox).labelsHidden().disabled(!row.canRename)
                    Text(title).font(.headline).lineLimit(1).help(title)
                    Spacer(minLength: 0)
                    if row.canEdit {
                        Button("核对", action: edit).controlSize(.small)
                    }
                }.frame(height: 22)
                Text(row.proposed ?? row.original)
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .help(row.proposed.map { row.original + "  →  " + $0 } ?? row.original)
                HStack(spacing: 6) {
                    Text(row.status.rawValue).foregroundStyle(statusColor)
                        .fixedSize().help(review?.error ?? row.status.rawValue)
                    if let best = review?.best {
                        Spacer(minLength: 0)
                        Text("最高分 " + best.chineseName).lineLimit(1)
                        Text(best.score, format: .percent.precision(.fractionLength(1)))
                            .monospacedDigit().fixedSize()
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? accent : Color.secondary.opacity(0.3), lineWidth: selected ? 2 : 1)
                .allowsHitTesting(false)
        }
        .task(id: row) {
            failed = false
            let result = await PhotoPreviews.shared.load(plan, row: row)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
        .onDisappear { image = nil }
    }

    private var thumbnail: some View {
        Color.black.opacity(0.9)
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: preview(image), scale: 1)
                        .resizable().scaledToFit()
                } else if failed {
                    Label("无法预览", systemImage: "photo").foregroundStyle(.white)
                } else {
                    ProgressView().controlSize(.small).colorScheme(.dark)
                }
            }
            .contentShape(Rectangle())
    }

    private func preview(_ image: CGImage) -> CGImage {
        let size = CGSize(width: image.width, height: image.height)
        guard showBirds, let crop = review?.thumbnailCrop(in: size, aspectRatio: ratio) else { return image }
        return image.cropping(to: crop) ?? image
    }
}
