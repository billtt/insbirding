import Foundation

public enum BirdDeduplication {
    public static func suppressNested(_ birds:[RecognizedBird])->(birds:[RecognizedBird],aliases:[String:String]) {
        var active=birds,aliases:[String:String]=[:]
        while true {
            var duplicate:(String,String)?
            for i in active.indices {
                for j in active.indices where j>i {
                    let a=active[i],b=active[j]
                    guard let species=a.candidates.first?.id,species == b.candidates.first?.id else { continue }
                    let small=a.box.width*a.box.height<=b.box.width*b.box.height ? a : b
                    let large=small.id == a.id ? b : a
                    let s=small.box,l=large.box,sa=s.width*s.height,la=l.width*l.height
                    guard sa>0,la>0 else { continue }
                    let intersection=max(0,min(s.x+s.width,l.x+l.width)-max(s.x,l.x))*max(0,min(s.y+s.height,l.y+l.height)-max(s.y,l.y))
                    guard intersection/sa >= 0.9 else { continue }
                    let ss=small.detectionScore ?? 0,ls=large.detectionScore ?? 0
                    let winner=(sa<la*0.9 && ss>=ls*0.7) || ss>ls ? small : large
                    let loser=winner.id == small.id ? large : small
                    duplicate=(loser.id,winner.id);break
                }
                if duplicate != nil { break }
            }
            guard let (loser,winner)=duplicate else { break }
            aliases[loser]=winner;active.removeAll { $0.id == loser }
        }
        for key in Array(aliases.keys) {
            var target=aliases[key]!
            while let next=aliases[target] { target=next }
            aliases[key]=target
        }
        return (active,aliases)
    }
}
