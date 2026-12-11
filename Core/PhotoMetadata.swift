import Foundation

public struct PhotoMetadata: Codable, Sendable {
    public var capturedAt: String?
    public var captureTimeZone: String?
    public var latitude: Double?
    public var longitude: Double?
    public var burstKey: String?
    public var sequenceNumber: Int?
    public var groupingEvidence: String { burstKey == nil ? "missing_burst_metadata" : "sony_sequence_counter_provisional" }

    public static func read(_ data: Data, filename: String) -> PhotoMetadata {
        var result=PhotoMetadata()
        // Only inspect JPEG metadata segments, never compressed image pixels.
        let bytes=[UInt8](data.prefix(256*1024))
        guard bytes.count >= 4,bytes[0] == 0xff,bytes[1] == 0xd8 else { return result }
        var cursor=2
        while cursor+4 <= bytes.count {
            guard bytes[cursor] == 0xff else { break }
            let marker=bytes[cursor+1]
            if marker == 0xda || marker == 0xd9 { break }
            if marker == 0xff { cursor += 1;continue }
            let length=Int(bytes[cursor+2])*256+Int(bytes[cursor+3])
            guard length >= 2,cursor+2+length <= bytes.count else { break }
            if marker == 0xe1,length >= 8,Array(bytes[(cursor+4)..<(cursor+10)]) == [69,120,105,102,0,0] {
                result=parseTIFF(Array(bytes[(cursor+10)..<(cursor+2+length)]),filename:filename)
                break
            }
            cursor += 2+length
        }
        return result
    }
    private static func parseTIFF(_ bytes: [UInt8], filename: String) -> PhotoMetadata {
        var result=PhotoMetadata()
        guard let t=TIFF(bytes) else { return result }
        let root=t.entries(at:t.u32(4) ?? -1)
        let exif=t.entries(at:t.integer(root[0x8769]) ?? -1)
        let gps=t.entries(at:t.integer(root[0x8825]) ?? -1)
        if let date=t.string(exif[0x9003]),date.range(of:"^\\d{4}:\\d{2}:\\d{2} \\d{2}:\\d{2}:\\d{2}$",options:.regularExpression) != nil {
            result.capturedAt=String(date.prefix(10)).replacingOccurrences(of:":",with:"-")+"T"+date.dropFirst(11)
            if let sub=t.string(exif[0x9291]),!sub.isEmpty,sub.allSatisfy({$0.isASCII && $0.isNumber}) { result.capturedAt! += "."+sub }
        }
        if let offset=t.string(exif[0x9011]),offset.range(of:"^[+-](0[0-9]|1[0-4]):[0-5][0-9]$",options:.regularExpression) != nil { result.captureTimeZone=offset }
        if let maker=exif[0x927c],let start=t.valueOffset(maker),maker.count >= 14,start+12 <= bytes.count,
           String(bytes:bytes[start..<start+8],encoding:.ascii) == "SONY DSC" {
            let tags=t.entries(at:start+12)
            result.sequenceNumber=t.integer(tags[0xb04a])
        }
        if let sequence=result.sequenceNumber,sequence>0,let stamp=result.capturedAt,
           let model=t.string(root[0x0110]),model.contains("ILCE"),
           let regex=try? NSRegularExpression(pattern:"^([A-Za-z_]+)([0-9]{4,5})(?:_[0-9]+)?\\.[Jj][Pp][Ee]?[Gg]$"),
           let match=regex.firstMatch(in:filename,range:NSRange(filename.startIndex...,in:filename)),
           let prefixRange=Range(match.range(at:1),in:filename),let numberRange=Range(match.range(at:2),in:filename),
           let number=Int(filename[numberRange]) {
            let digits=filename[numberRange].count,modulus=digits == 4 ? 10000 : 100000
            let base=((number-sequence)%modulus+modulus)%modulus
            let camera=t.string(exif[0xa431]).flatMap { $0.isEmpty ? nil : $0 } ?? model
            result.burstKey="\(camera)|\(stamp.prefix(10))|\(filename[prefixRange])|\(base)"
        }
        if let lat=t.coordinate(gps[2]),let lon=t.coordinate(gps[4]),
           let latRef=t.string(gps[1]),["N","S"].contains(latRef),let lonRef=t.string(gps[3]),["E","W"].contains(lonRef),lat <= 90,lon <= 180 {
            result.latitude=latRef == "S" ? -lat : lat;result.longitude=lonRef == "W" ? -lon : lon
        }
        return result
    }
}

private struct TIFF {
    struct Entry { let type: Int;let count: Int;let at: Int }
    let b:[UInt8];let little:Bool
    init?(_ bytes:[UInt8]) {
        guard bytes.count >= 8,(bytes[0] == 73 && bytes[1] == 73) || (bytes[0] == 77 && bytes[1] == 77) else { return nil }
        b=bytes;little=bytes[0] == 73
        guard u16(2) == 42 else { return nil }
    }
    func u16(_ p:Int)->Int? {
        guard p >= 0,p <= b.count-2 else { return nil }
        return little ? Int(b[p])+Int(b[p+1])*256 : Int(b[p])*256+Int(b[p+1])
    }
    func u32(_ p:Int)->Int? {
        guard let a=u16(p),let c=u16(p+2) else { return nil }
        return little ? a+c*65536 : a*65536+c
    }
    func entries(at:Int)->[Int:Entry] {
        guard let count=u16(at),count <= 4096,at+2+count*12 <= b.count else { return [:] }
        var out:[Int:Entry]=[:]
        for i in 0..<count {
            let p=at+2+i*12
            guard let tag=u16(p),let type=u16(p+2),let size=u32(p+4) else { continue }
            out[tag]=Entry(type:type,count:size,at:p)
        }
        return out
    }
    func valueOffset(_ e:Entry)->Int? {
        let size:[Int:Int]=[1:1,2:1,3:2,4:4,5:8,7:1,9:4,10:8]
        guard let width=size[e.type],e.count>0,e.count<=b.count/width else { return nil }
        let length=e.count*width
        guard let start=length<=4 ? e.at+8 : u32(e.at+8),start>=0,start<=b.count-length else { return nil }
        return start
    }
    func integer(_ e:Entry?)->Int? {
        guard let e,e.count == 1,let start=valueOffset(e) else { return nil }
        switch e.type { case 3:return u16(start);case 4:return u32(start);default:return nil }
    }
    func string(_ e:Entry?)->String? {
        guard let e,e.type == 2,let start=valueOffset(e) else { return nil }
        return String(bytes:b[start..<start+e.count].prefix { $0 != 0 },encoding:.ascii)?.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    func coordinate(_ e:Entry?)->Double? {
        guard let e,e.type == 5,e.count == 3,let start=valueOffset(e) else { return nil }
        var parts:[Double]=[]
        for i in 0..<3 {
            guard let n=u32(start+i*8),let d=u32(start+i*8+4),d>0 else { return nil }
            parts.append(Double(n)/Double(d))
        }
        guard parts[1]<60,parts[2]<60 else { return nil }
        return parts[0]+parts[1]/60+parts[2]/3600
    }
}
