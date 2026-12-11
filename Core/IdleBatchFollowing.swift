import Foundation

public struct IdleBatchFollowing: Sendable {
    public let interval:Double
    private var lastInteraction:Double
    private var touching=false
    public init(now:Double,interval:Double=10) { lastInteraction=now;self.interval=interval }
    public mutating func interaction(now:Double,touching:Bool=false) { lastInteraction=now;self.touching=touching }
    public func allowsNewBatch(at now:Double)->Bool { !touching && now-lastInteraction >= interval }
}
