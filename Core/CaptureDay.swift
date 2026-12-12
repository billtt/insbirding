import Foundation

public enum CaptureDay {
    public static func key(from timestamp:String?)->String? {
        guard let timestamp,timestamp.count>=10 else { return nil }
        let key=String(timestamp.prefix(10))
        guard key.range(of:"^[0-9]{4}-[0-9]{2}-[0-9]{2}$",options:.regularExpression) != nil else { return nil }
        let parts=key.split(separator:"-").compactMap { Int($0) }
        guard parts.count==3,(1...12).contains(parts[1]),(1...31).contains(parts[2]) else { return nil }
        return key
    }
    public static func key(for date:Date,calendar:Calendar = .current)->String {
        let parts=calendar.dateComponents([.year,.month,.day],from:date)
        return String(format:"%04d-%02d-%02d",parts.year ?? 1970,parts.month ?? 1,parts.day ?? 1)
    }
    public static func date(for key:String)->Date? {
        let parts=key.split(separator:"-").compactMap { Int($0) }
        guard parts.count==3 else { return nil }
        return Calendar.current.date(from:DateComponents(year:parts[0],month:parts[1],day:parts[2],hour:12))
    }
}
public extension BirdBatch {
    var dateKey: String? { ordered.lazy.compactMap(\.captureDay).first }
}
public extension BirdPhoto {
    var captureDay: String? { CaptureDay.key(from: result?.capturedAt ?? captureMetadata?.capturedAt) }
}
