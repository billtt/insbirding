import SwiftUI
import PhotosUI
import Photos
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import InsBirdingCore

struct ImportedPhoto: Sendable { let url:URL;let filename:String }

// Only the images explicitly selected in Apple's picker are handed to the app.
struct PhotoLibraryPicker:UIViewControllerRepresentable {
    let selected:([PHPickerResult])->Void
    func makeCoordinator()->Coordinator { Coordinator(selected:selected) }
    func makeUIViewController(context:Context)->PHPickerViewController {
        var config=PHPickerConfiguration();config.filter = .images;config.selectionLimit=0
        config.selection = .ordered;config.preferredAssetRepresentationMode = .current
        let picker=PHPickerViewController(configuration:config);picker.delegate=context.coordinator;return picker
    }
    func updateUIViewController(_ controller:PHPickerViewController,context:Context) {}
    final class Coordinator:NSObject,PHPickerViewControllerDelegate {
        let selected:([PHPickerResult])->Void
        init(selected:@escaping([PHPickerResult])->Void) { self.selected=selected }
        func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]) { selected(results) }
    }
}

struct BirdCameraPicker:UIViewControllerRepresentable {
    let completed:(Result<ImportedPhoto?,Error>)->Void
    func makeCoordinator()->Coordinator { Coordinator(completed:completed) }
    func makeUIViewController(context:Context)->UIImagePickerController {
        let picker=UIImagePickerController();picker.sourceType = .camera;picker.mediaTypes=[UTType.image.identifier]
        picker.cameraCaptureMode = .photo;picker.delegate=context.coordinator;return picker
    }
    func updateUIViewController(_ controller:UIImagePickerController,context:Context) {}
    final class Coordinator:NSObject,UIImagePickerControllerDelegate,UINavigationControllerDelegate {
        let completed:(Result<ImportedPhoto?,Error>)->Void
        init(completed:@escaping(Result<ImportedPhoto?,Error>)->Void) { self.completed=completed }
        func imagePickerControllerDidCancel(_ picker:UIImagePickerController) { completed(.success(nil)) }
        func imagePickerController(_ picker:UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]) {
            do {
                guard let image=info[.originalImage] as? UIImage,let pixels=image.cgImage else { throw PhotoLibraryAccess.failure("未取得拍摄照片。") }
                var metadata=info[.mediaMetadata] as? [String:Any] ?? [:]
                let orientation:Int
                switch image.imageOrientation {
                case .up:orientation=1;case .upMirrored:orientation=2;case .down:orientation=3;case .downMirrored:orientation=4
                case .leftMirrored:orientation=5;case .right:orientation=6;case .rightMirrored:orientation=7;case .left:orientation=8
                @unknown default:orientation=1
                }
                metadata[kCGImagePropertyOrientation as String]=orientation
                let name="Camera-"+UUID().uuidString.prefix(8)+".jpg"
                let url=PhotoLibraryAccess.temporaryFile(extension:"jpg")
                try PhotoLibraryAccess.writeJPEG(pixels,to:url,metadata:metadata)
                completed(.success(ImportedPhoto(url:url,filename:name)))
            } catch { completed(.failure(error)) }
        }
    }
}

enum PhotoLibraryAccess {
    static func failure(_ message:String)->NSError { NSError(domain:"InsBirdingPhotos",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    static func temporaryFile(extension suffix:String)->URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("InsBirding-"+UUID().uuidString).appendingPathExtension(suffix)
    }
    static func selectedFile(_ item:PHPickerResult) async throws -> ImportedPhoto {
        let provider=item.itemProvider
        guard let type=provider.registeredTypeIdentifiers.first(where:{UTType($0)?.conforms(to:.image) == true}) else { throw failure("所选项目不是可读取的照片。") }
        let suggestedName=provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier:type) { url,error in
                do {
                    if let error { throw error }
                    guard let url else { throw failure("无法下载所选照片，请检查 iCloud 连接后重试。") }
                    let suffix=url.pathExtension.isEmpty ? (UTType(type)?.preferredFilenameExtension ?? "jpg") : url.pathExtension
                    let copy=temporaryFile(extension:suffix)
                    try FileManager.default.copyItem(at:url,to:copy)
                    var name=(suggestedName ?? url.lastPathComponent) as NSString
                    if name.pathExtension.isEmpty { name=(name as String)+"."+suffix as NSString }
                    continuation.resume(returning:ImportedPhoto(url:copy,filename:name.lastPathComponent))
                } catch { continuation.resume(throwing:error) }
            }
        }
    }
    static func writeJPEG(_ image:CGImage,to url:URL,metadata:[String:Any]=[:]) throws {
        guard let destination=CGImageDestinationCreateWithURL(url as CFURL,UTType.jpeg.identifier as CFString,1,nil) else { throw failure("无法创建照片文件。") }
        var properties=metadata;properties[kCGImageDestinationLossyCompressionQuality as String]=0.96
        CGImageDestinationAddImage(destination,image,properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw failure("照片写入失败。") }
    }
}

actor PhotoImportPreparation {
    static let shared=PhotoImportPreparation()
    func normalize(_ item:ImportedPhoto)throws->ImportedPhoto {
        guard let source=CGImageSourceCreateWithURL(item.url as CFURL,nil) else { throw PhotoLibraryAccess.failure("无法解码所选照片。") }
        // Preserve original JPEG bytes, including Sony MakerNotes and content hashes.
        if CGImageSourceGetType(source) as String? == UTType.jpeg.identifier { return item }
        var metadata=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any] ?? [:]
        let width=metadata[kCGImagePropertyPixelWidth as String] as? Int ?? 8192
        let height=metadata[kCGImagePropertyPixelHeight as String] as? Int ?? 8192
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:min(8192,max(width,height))]
        guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { throw PhotoLibraryAccess.failure("此照片格式无法读取。") }
        metadata[kCGImagePropertyOrientation as String]=1
        if var tiff=metadata[kCGImagePropertyTIFFDictionary as String] as? [String:Any] { tiff[kCGImagePropertyTIFFOrientation as String]=1;metadata[kCGImagePropertyTIFFDictionary as String]=tiff }
        let output=PhotoLibraryAccess.temporaryFile(extension:"jpg")
        try PhotoLibraryAccess.writeJPEG(image,to:output,metadata:metadata)
        return ImportedPhoto(url:output,filename:(item.filename as NSString).deletingPathExtension+".jpg")
    }
}

actor BirdCropExport {
    static let shared=BirdCropExport()
    func jpeg(url:URL,box:BirdBox)throws->Data {
        try autoreleasepool {
            guard [box.x,box.y,box.width,box.height].allSatisfy(\.isFinite),box.width>0,box.height>0,
                  let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                  let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
                  let width=properties[kCGImagePropertyPixelWidth as String] as? Int,
                  let height=properties[kCGImagePropertyPixelHeight as String] as? Int,
                  let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:max(width,height)] as CFDictionary) else { throw PhotoLibraryAccess.failure("无法读取当前鸟图。") }
            let rect=CGRect(x:box.x*Double(image.width),y:box.y*Double(image.height),width:box.width*Double(image.width),height:box.height*Double(image.height)).integral.intersection(CGRect(x:0,y:0,width:image.width,height:image.height))
            guard !rect.isNull,!rect.isEmpty,let crop=image.cropping(to:rect) else { throw PhotoLibraryAccess.failure("鸟图裁剪区域无效。") }
            let output=NSMutableData()
            guard let destination=CGImageDestinationCreateWithData(output,UTType.jpeg.identifier as CFString,1,nil) else { throw PhotoLibraryAccess.failure("无法导出鸟图。") }
            CGImageDestinationAddImage(destination,crop,[kCGImageDestinationLossyCompressionQuality:0.96,kCGImagePropertyOrientation:1] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw PhotoLibraryAccess.failure("鸟图导出失败。") }
            return output as Data
        }
    }
    func save(url:URL,box:BirdBox?,filename:String) async throws {
        let status=await PHPhotoLibrary.requestAuthorization(for:.addOnly)
        guard status == .authorized || status == .limited else { throw PhotoLibraryAccess.failure("未获准保存到相册，请在系统设置中允许 InsBirding 添加照片。") }
        let data = try box.map { try jpeg(url:url,box:$0) }
        try await PHPhotoLibrary.shared().performChanges {
            let request=PHAssetCreationRequest.forAsset()
            let options=PHAssetResourceCreationOptions()
            options.originalFilename=(filename as NSString).lastPathComponent
            if let data {
                request.addResource(with:.photo,data:data,options:options)
            } else {
                // Photos copies the source file, including its original resolution and metadata.
                request.addResource(with:.photo,fileURL:url,options:options)
            }
        }
    }
}

@MainActor final class PhotoSaveFeedback: ObservableObject {
    @Published private(set) var event: UUID?

    func saved() {
        event = UUID()
        UIAccessibility.post(notification: .announcement, argument: "已保存到相册")
    }

    func hide() async {
        do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
        event = nil
    }
}

/// Present once per screen, outside clipped thumbnails and scrolling grids.
private struct PhotoSaveOverlay: ViewModifier {
    @StateObject private var feedback = PhotoSaveFeedback()

    func body(content: Content) -> some View {
        content.environmentObject(feedback)
            .overlay(alignment: .top) {
                if feedback.event != nil {
                    Label("已保存到相册", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(.black.opacity(0.84), in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                        .padding(.top, 12).allowsHitTesting(false)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("photoSavedToast")
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task(id: feedback.event) { await feedback.hide() }
                }
            }
            .animation(.easeOut(duration: 0.18), value: feedback.event != nil)
    }
}

extension View {
    func photoSaveFeedback() -> some View { modifier(PhotoSaveOverlay()) }
}

struct SaveBirdPhotoButton:View {
    @EnvironmentObject private var feedback: PhotoSaveFeedback
    let url:URL
    let box:BirdBox?
    var filename: String?
    var overlayStyle = true
    var accessibilityID="saveBirdToPhotos"
    @State private var saving=false
    @State private var notice:String?
    var body:some View {
        Button {
            guard !saving else { return }
            // Capture the exact visible photo and bird before permission / encoding waits.
            let source=url,target=box
            let name = target == nil ? (filename ?? source.lastPathComponent) : "InsBirding-"+UUID().uuidString.prefix(8)+".jpg"
            saving=true
            Task {
                do {
                    try await BirdCropExport.shared.save(url:source,box:target,filename:name)
                    feedback.saved()
                }
                catch { notice=error.localizedDescription }
                saving=false
            }
        } label: {
            Group { if saving { ProgressView().tint(overlayStyle ? .white : .teal) } else { Image(systemName:"square.and.arrow.down").font(.body.weight(.semibold)) } }
                .frame(width:44,height:44).background(overlayStyle ? Color.black.opacity(0.55) : Color.teal.opacity(0.11),in:Circle())
        }.buttonStyle(.plain).foregroundStyle(overlayStyle ? Color.white : .teal).disabled(saving)
            .accessibilityLabel(box == nil ? "保存全图到相册" : "保存鸟图到相册").accessibilityIdentifier(accessibilityID)
            .alert("保存失败",isPresented:Binding(get:{notice != nil},set:{if !$0 { notice=nil }})) { Button("好") { notice=nil } } message: { Text(notice ?? "") }
    }
}
