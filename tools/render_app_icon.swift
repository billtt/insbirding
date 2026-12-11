import AppKit
import ImageIO
import UniformTypeIdentifiers
let output=CommandLine.arguments[1]
let context=CGContext(data:nil,width:1024,height:1024,bitsPerComponent:8,bytesPerRow:1024*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(CGColor(red:0.035,green:0.22,blue:0.21,alpha:1));context.fill(CGRect(x:0,y:0,width:1024,height:1024))
NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:false)
let base=NSImage(systemSymbolName:"bird",accessibilityDescription:nil)!
let symbol=base.withSymbolConfiguration(.init(pointSize:640,weight:.regular))!.withSymbolConfiguration(.init(paletteColors:[NSColor(srgbRed:0.95,green:0.98,blue:0.94,alpha:1)]))!
let scale=min(650/symbol.size.width,650/symbol.size.height)
symbol.draw(in:NSRect(x:(1024-symbol.size.width*scale)/2,y:(1024-symbol.size.height*scale)/2,width:symbol.size.width*scale,height:symbol.size.height*scale))
NSGraphicsContext.restoreGraphicsState()
let destination=CGImageDestinationCreateWithURL(URL(fileURLWithPath:output) as CFURL,UTType.png.identifier as CFString,1,nil)!
CGImageDestinationAddImage(destination,context.makeImage()!,nil)
precondition(CGImageDestinationFinalize(destination))
print("Saved opaque 1024x1024 bird icon")
