import Foundation
import CoreML
import CoreGraphics
import CoreVideo
import ImageIO
import InsBirdingCore

struct BirdDetection { let box:BirdBox;let score:Double }

enum LocalPhotoProcessing {
    static func failure(_ message:String)->NSError { NSError(domain:"LocalBirding",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    static func decode(_ data:Data)throws->CGImage {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:8192,kCGImageSourceShouldCacheImmediately:true
              ] as CFDictionary) else { throw failure("照片解码失败。") }
        return image
    }
    static func tensor(image:CGImage,box:BirdBox)throws->Data {
        let rect=CGRect(x:box.x*Double(image.width),y:box.y*Double(image.height),width:box.width*Double(image.width),height:box.height*Double(image.height)).integral.intersection(CGRect(x:0,y:0,width:image.width,height:image.height))
        guard !rect.isEmpty,let crop=image.cropping(to:rect) else { throw failure("鸟图裁剪区域无效。") }
        var rgba=[UInt8](repeating:0,count:224*224*4)
        let drawn=rgba.withUnsafeMutableBytes { raw->Bool in
            guard let context=CGContext(data:raw.baseAddress,width:224,height:224,bitsPerComponent:8,bytesPerRow:224*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(crop,in:CGRect(x:0,y:0,width:224,height:224));return true
        }
        guard drawn else { throw failure("鸟图预处理失败。") }
        let means:[Float]=[0.48145466,0.4578275,0.40821073],std:[Float]=[0.26862954,0.26130258,0.27577711]
        var tensor=[Float](repeating:0,count:3*224*224)
        for c in 0..<3 { for pixel in 0..<224*224 { tensor[c*224*224+pixel]=(Float(rgba[pixel*4+c])/255-means[c])/std[c] } }
        return tensor.withUnsafeBytes { Data($0) }
    }
    static func detect(image:CGImage,model:MLModel)throws->[BirdDetection] {
        let side=model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint?.pixelsWide ?? 960
        var buffer:CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault,side,side,kCVPixelFormatType_32BGRA,[kCVPixelBufferCGImageCompatibilityKey:true,kCVPixelBufferCGBitmapContextCompatibilityKey:true] as CFDictionary,&buffer) == kCVReturnSuccess,let buffer else { throw failure("检测输入分配失败。") }
        let scale=min(Double(side)/Double(image.width),Double(side)/Double(image.height))
        let w=(Double(image.width)*scale).rounded(),h=(Double(image.height)*scale).rounded()
        let x=((Double(side)-w)/2).rounded(.down),y=((Double(side)-h)/2).rounded(.down)
        CVPixelBufferLockBaseAddress(buffer,[])
        let drawn:Bool
        if let context=CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:side,height:side,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue) {
            context.setFillColor(CGColor(gray:114.0/255,alpha:1));context.fill(CGRect(x:0,y:0,width:side,height:side))
            context.interpolationQuality = .high
            context.draw(image,in:CGRect(x:x,y:y,width:w,height:h));drawn=true
        } else { drawn=false }
        CVPixelBufferUnlockBaseAddress(buffer,[])
        guard drawn else { throw failure("检测图像预处理失败。") }
        let features=try MLDictionaryFeatureProvider(dictionary:["image":MLFeatureValue(pixelBuffer:buffer)])
        let output=try model.prediction(from:features)
        guard let name=model.modelDescription.outputDescriptionsByName.keys.sorted().first,
              let rows=output.featureValue(for:name)?.multiArrayValue,
              rows.shape.count == 3,rows.shape[0].intValue == 1,rows.shape[2].intValue == 6 else { throw failure("找鸟模型输出格式不符。") }
        var birds:[BirdDetection]=[]
        for row in 0..<rows.shape[1].intValue {
            let values=(0..<6).map { rows[[0,NSNumber(value:row),NSNumber(value:$0)]].doubleValue }
            guard values.allSatisfy(\.isFinite),values[4]>=0.25,Int(values[5].rounded()) == 14 else { continue }
            let score=values[4]
            let left=max(0,(values[0]-x)/w),top=max(0,(values[1]-y)/h)
            let right=min(1,(values[2]-x)/w),bottom=min(1,(values[3]-y)/h)
            guard right>left,bottom>top else { continue }
            let px=(right-left)*0.15,py=(bottom-top)*0.15
            let bx=max(0,left-px),by=max(0,top-py)
            birds.append(BirdDetection(box:BirdBox(x:bx,y:by,width:min(1,right+px)-bx,height:min(1,bottom+py)-by),score:score))
        }
        return birds.sorted { $0.score>$1.score }
    }
}
