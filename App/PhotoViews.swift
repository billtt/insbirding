import SwiftUI
import ImageIO
import InsBirdingCore

private struct PhotoRequest: Hashable {
    let url: URL
    let box: BirdBox?
    let maxPixels: Int
}

// Serialize decoding so a long batch cannot decode many full-size JPEGs at once.
private actor PhotoPixels {
    static let shared = PhotoPixels()
    private let cache = NSCache<NSString, UIImage>()
    init() { cache.totalCostLimit = 64 * 1024 * 1024; cache.countLimit = 100 }
    func load(_ request: PhotoRequest) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let key = "\(request.url.path)|\(String(describing: request.box))|\(request.maxPixels)" as NSString
        if let image = cache.object(forKey: key) { return image }
        guard let source = CGImageSourceCreateWithURL(request.url as CFURL, nil) else { return nil }
        let fraction = request.box.map { max(0.02, max($0.width, $0.height)) } ?? 1
        let decodeLimit = request.maxPixels <= 200 ? 2048 : 8192
        let decodeSize = min(decodeLimit, Int(ceil(Double(request.maxPixels) / fraction)))
        guard var pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: decodeSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { return nil }
        if let box = request.box {
            let bounds = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
            let crop = CGRect(x: box.x * Double(pixels.width), y: box.y * Double(pixels.height),
                              width: box.width * Double(pixels.width), height: box.height * Double(pixels.height))
                .integral.intersection(bounds)
            guard !crop.isNull, crop.width > 0, crop.height > 0, let cropped = pixels.cropping(to: crop) else { return nil }
            pixels = cropped
        }
        var image = UIImage(cgImage: pixels)
        let scale = min(1, CGFloat(request.maxPixels) / max(image.size.width, image.size.height))
        if scale < 1 || request.box != nil {
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            image = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        }
        cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4))
        return image
    }
}

private struct LoadedPhoto<Content: View>: View {
    let request: PhotoRequest
    @ViewBuilder let content: (UIImage) -> Content
    @State private var image: UIImage?
    @State private var loadedRequest: PhotoRequest?
    @State private var failed = false
    var body: some View {
        Group {
            if loadedRequest == request, let image { content(image) }
            else if loadedRequest == request && failed { Image(systemName: "photo").foregroundStyle(.secondary) }
            else { ProgressView().tint(.gray) }
        }
        .task(id: request) {
            let result = await PhotoPixels.shared.load(request)
            guard !Task.isCancelled else { return }
            image = result; failed = result == nil; loadedRequest = request
        }
    }
}

struct Thumbnail: View {
    let url: URL
    var box: BirdBox? = nil
    var body: some View {
        GeometryReader { geometry in
            LoadedPhoto(request: PhotoRequest(url: url, box: box, maxPixels: 180)) { image in
                Image(uiImage: image).resizable().scaledToFill()
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }.background(Color.secondary.opacity(0.12))
    }
}

struct BirdZoomTarget: Identifiable {
    let id = UUID()
    let url: URL
    let box: BirdBox?
    var filename: String?
}

struct BirdImageView: View {
    let url: URL
    let filename: String
    let birds: [RecognizedBird]
    let selectedBirdID: String?
    let vertical: Bool
    let selectBird: (String) -> Void
    let showBird: (URL, BirdBox?) -> Void
    let photoIndex:Int
    let photoCount:Int
    let previousEnabled:Bool
    let nextEnabled:Bool
    let previous:()->Void
    let next:()->Void
    let representative:Bool
    let confirmRepresentative:()->Void
    private var box: BirdBox? { (birds.first { $0.id == selectedBirdID } ?? birds.first)?.box }
    var body: some View {
        GeometryReader { geometry in
            let gap: CGFloat = 10
            if vertical {
                VStack(spacing: gap) {
                    if box != nil { enlargedBird.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    HStack(spacing:2) {
                        stepButton(-1,enabled:previousEnabled,action:previous)
                        fullImage
                        stepButton(1,enabled:nextEnabled,action:next)
                    }.frame(height:box == nil ? geometry.size.height : max(1,(geometry.size.height-gap)*0.38))
                }
            } else {
                HStack(spacing: gap) {
                    if box != nil { enlargedBird.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    fullImage.frame(width: box == nil ? geometry.size.width : max(1, (geometry.size.width - gap) * 0.52))
                }
            }
        }
        .padding(8)
    }
    private func birdSelector(_ bird: RecognizedBird, index: Int, width: CGFloat, height: CGFloat) -> some View {
        let selected = bird.id == selectedBirdID
        let x = min(width - 11, max(11, CGFloat(bird.box.x) * width + 11))
        let y = min(height - 11, max(11, CGFloat(bird.box.y) * height + 11))
        return Button { selectBird(bird.id) } label: {
            Text("\(index + 1)").font(.caption2.bold()).foregroundStyle(selected ? Color.black : Color.yellow)
                .frame(width: 22, height: 22)
                .background(selected ? Color.yellow : Color.black.opacity(0.75), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).position(x: x, y: y)
            .accessibilityLabel("鸟框 \(index + 1)：" + (bird.candidates.first?.chineseName ?? "待识别"))
            .accessibilityValue(selected ? "已选中" : "未选中")
            .accessibilityIdentifier("bird-box-" + bird.id)
    }
    private var fullImage: some View {
        GeometryReader { geometry in
            LoadedPhoto(request: PhotoRequest(url: url, box: nil, maxPixels: 2048)) { image in
                let scale = min(geometry.size.width / image.size.width, geometry.size.height / image.size.height)
                let width = image.size.width * scale, height = image.size.height * scale
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image).resizable().frame(width: width, height: height).accessibilityLabel("全图与鸟框").accessibilityIdentifier("fullPhotoBitmap")
                        .contentShape(Rectangle())
                        .onTapGesture { point in
                            if let id = BirdHitTest.selectedID(x: point.x / width, y: point.y / height, birds: birds, currentID: selectedBirdID) {
                                selectBird(id)
                            } else { showBird(url, nil) }
                        }
                        .accessibilityAction(named: "全屏查看全图") { showBird(url, nil) }
                    ForEach(birds) { bird in
                        let box = bird.box
                        Rectangle().strokeBorder(.yellow, style: StrokeStyle(lineWidth: 2, dash: bird.id == selectedBirdID ? [] : [6, 4]))
                            .frame(width: box.width * width, height: box.height * height)
                            .offset(x: box.x * width, y: box.y * height).allowsHitTesting(false)
                    }
                    if birds.count > 1 {
                        ForEach(Array(birds.enumerated()), id: \.element.id) { index, bird in
                            birdSelector(bird, index: index, width: width, height: height)
                        }
                    }
                }.frame(width: width, height: height).contentShape(Rectangle())
                    .overlay(alignment:.topTrailing) {
                        Button(action:confirmRepresentative) {
                            Circle()
                                .fill(representative ? Color(red:0.55,green:0.80,blue:1) : .clear)
                                .overlay { Circle().strokeBorder(.white.opacity(0.65),lineWidth:representative ? 0 : 1.5) }
                                .frame(width:12,height:12)
                                .frame(width:44,height:44).contentShape(Rectangle())
                        }.buttonStyle(.plain).padding(4)
                            .accessibilityLabel(representative ? "已设为代表照片" : "设为代表照片")
                            .accessibilityValue(representative ? "已选中" : "未选中")
                            .accessibilityIdentifier("representativePhotoSelection")
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }
        .overlay(alignment:.topLeading) {
            Text("\(photoIndex) / \(photoCount)").font(.caption2.monospacedDigit())
                .padding(.horizontal,7).padding(.vertical,4).foregroundStyle(.white)
                .background(.black.opacity(0.6),in:Capsule()).padding(4).allowsHitTesting(false)
                .accessibilityIdentifier("photoCounter")
        }
        .overlay(alignment:.bottomLeading) {
            SaveBirdPhotoButton(url:url,box:nil,filename:filename,accessibilityID:"saveFullPhoto").padding(4)
        }
        .overlay(alignment:.bottomTrailing) {
            if birds.count>1 {
                Text("鸟 \((birds.firstIndex(where:{$0.id==selectedBirdID}) ?? 0)+1)/\(birds.count)")
                    .font(.caption2).padding(4).foregroundStyle(.white).background(.black.opacity(0.6),in:Capsule()).padding(4)
                    .allowsHitTesting(false).accessibilityIdentifier("birdSelection")
            }
        }
    }
    private func stepButton(_ step:Int,enabled:Bool,action:@escaping()->Void)->some View {
        Button(action:action) {
            Image(systemName:step<0 ? "chevron.left" : "chevron.right").font(.title3.weight(.semibold))
                .frame(width:44,height:52).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.white).disabled(!enabled)
            .accessibilityLabel(step<0 ? "上一张" : "下一张")
    }
    private var enlargedBird: some View {
        GeometryReader { geometry in
            if let box {
                Button { showBird(url, box) } label: {
                    LoadedPhoto(request: PhotoRequest(url: url, box: box, maxPixels: 1600)) { image in
                        let scale = min(geometry.size.width / image.size.width, geometry.size.height / image.size.height)
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(width: image.size.width * scale, height: image.size.height * scale)
                            .overlay(Rectangle().strokeBorder(.yellow, lineWidth: 2))
                    }.frame(width: geometry.size.width, height: geometry.size.height)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.bold()).padding(8).background(.black.opacity(0.45), in: Circle()).padding(8)
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.white)
                    .accessibilityLabel("全屏查看鸟图").accessibilityIdentifier("enlargedBird")
                .overlay(alignment:.topTrailing) { SaveBirdPhotoButton(url:url,box:box).padding(6) }
            } else {
                Text("等待鸟框").font(.caption).foregroundStyle(.white.opacity(0.6))
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
    }
}

struct BirdFullScreenView: View {
    let url: URL
    let box: BirdBox?
    var filename: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            LoadedPhoto(request: PhotoRequest(url: url, box: box, maxPixels: 4096)) { image in
                ZoomableBirdImage(image: image)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                SaveBirdPhotoButton(url:url,box:box,filename:filename,accessibilityID:box == nil ? "saveOriginalFullScreen" : "saveBirdFullScreen")
                Spacer()
                Button { dismiss() } label: {
                Image(systemName: "xmark").font(.title3.bold()).frame(width: 52, height: 52)
                    .background(.black.opacity(0.6), in: Circle())
            }.foregroundStyle(.white).padding(12)
                .accessibilityLabel("关闭全屏").accessibilityIdentifier("closeBirdFullScreen")
            }.padding(.leading,12)
        }.photoSaveFeedback().statusBarHidden()
    }
}

private struct ZoomableBirdImage: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> BirdZoomScrollView { BirdZoomScrollView(image: image) }
    func updateUIView(_ view: BirdZoomScrollView, context: Context) { view.setImage(image) }
}

private final class BirdZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var lastViewport = CGSize.zero
    init(image: UIImage) {
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .black
        showsHorizontalScrollIndicator = false; showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        bouncesZoom = true; decelerationRate = .fast
        accessibilityIdentifier = "zoomableBird"
        addSubview(imageView); setImage(image)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2; addGestureRecognizer(doubleTap)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setImage(_ image: UIImage) {
        guard imageView.image !== image else { return }
        imageView.image = image; lastViewport = .zero; setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let image = imageView.image else { return }
        if lastViewport != bounds.size {
            lastViewport = bounds.size
            minimumZoomScale = 0.001; maximumZoomScale = 100
            zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: image.size)
            contentSize = image.size
            let fit = min(bounds.width / image.size.width, bounds.height / image.size.height)
            minimumZoomScale = fit; maximumZoomScale = fit * 8
            setZoomScale(fit, animated: false)
            centerImage()
            contentOffset = CGPoint(x:-contentInset.left,y:-contentInset.top)
        }
        centerImage()
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerImage() }
    private func centerImage() {
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        let inset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        if contentInset != inset { contentInset = inset }
        accessibilityValue = String(format: "%.2f×", zoomScale / max(minimumZoomScale, 0.001))
    }
    @objc private func toggleZoom(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale * 1.05 { setZoomScale(minimumZoomScale, animated: true) }
        else {
            let scale = min(maximumZoomScale, minimumZoomScale * 2.5)
            let point = recognizer.location(in: imageView)
            let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}

/// Square stage with the complete crop visible, like the two-column export.
struct SummaryCrop: View {
    let url: URL
    let box: BirdBox
    var body: some View {
        Color(uiColor: .tertiarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                LoadedPhoto(request: PhotoRequest(url: url, box: box, maxPixels: 720)) { image in
                    Image(uiImage: image).resizable().scaledToFit()
                }
            }.clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
