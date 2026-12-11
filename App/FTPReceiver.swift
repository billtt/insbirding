import Foundation
import Network
import Darwin

// Small receive-only FTP endpoint for Sony cameras on local Wi-Fi or Personal Hotspot.
// No directory browsing, downloads, delete, rename, active mode, or arbitrary paths.
final class FTPReceiver {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "insbirding.ftp")
    private var sessions: [UUID: FTPSession] = [:]
    struct LocalAddress:Equatable {
        let interface:String
        let address:String
        var isUp=true
        var isLoopback=false
    }
    static func usableAddresses(_ entries:[LocalAddress])->[LocalAddress] {
        func priority(_ name:String)->Int {
            if name.hasPrefix("bridge") { return 0 }
            if name == "en0" { return 1 }
            return 2
        }
        let candidates=entries.filter { item in
            guard item.isUp,!item.isLoopback,
                  item.interface.hasPrefix("en") || item.interface.hasPrefix("bridge") || item.interface.hasPrefix("ap"),
                  let ip=IPv4Address(item.address),let first=ip.rawValue.first else { return false }
            return first != 0 && first != 127 && first < 224
        }.sorted {
            if priority($0.interface) != priority($1.interface) { return priority($0.interface)<priority($1.interface) }
            return ($0.interface,$0.address)<($1.interface,$1.address)
        }
        var seen=Set<String>()
        return candidates.filter { seen.insert($0.address).inserted }
    }
    static func localInterfaces()->[LocalAddress] {
        var ptr:UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ptr)==0 else { return [] }
        defer { freeifaddrs(ptr) }
        var entries:[LocalAddress]=[],current=ptr
        while let p=current {
            defer { current=p.pointee.ifa_next }
            guard let address=p.pointee.ifa_addr,address.pointee.sa_family==UInt8(AF_INET) else { continue }
            var host=[CChar](repeating:0,count:Int(NI_MAXHOST))
            guard getnameinfo(address,socklen_t(address.pointee.sa_len),&host,socklen_t(host.count),nil,0,NI_NUMERICHOST)==0 else { continue }
            let flags=p.pointee.ifa_flags
            entries.append(LocalAddress(interface:String(cString:p.pointee.ifa_name),address:String(cString:host),
                isUp:flags & UInt32(IFF_UP) != 0,isLoopback:flags & UInt32(IFF_LOOPBACK) != 0))
        }
        return usableAddresses(entries)
    }
    static func localAddresses()->[String] { localInterfaces().map(\.address) }
    static func localAddress()->String { localAddresses().first ?? "" }
    static func listeningStatus()->String {
        let addresses=localAddresses()
        return addresses.isEmpty ? "接收中 · 等待局域网地址" : "接收中 · "+addresses.joined(separator:" / ")+":2121"
    }
    // Use the established control connection's actual local endpoint for PASV,
    // never a preferred interface or a guessed hotspot gateway.
    static func localIPv4Address(_ endpoint:NWEndpoint?)->String? {
        guard case .hostPort(let host,_)=endpoint else { return nil }
        let bytes:[UInt8]
        switch host {
        case .ipv4(let ip):bytes=Array(ip.rawValue)
        case .ipv6(let ip):
            let raw=Array(ip.rawValue)
            guard raw.count==16,raw.prefix(10).allSatisfy({$0==0}),raw[10]==255,raw[11]==255 else { return nil }
            bytes=Array(raw.suffix(4))
        case .name(let name,_):
            guard let ip=IPv4Address(name) else { return nil };bytes=Array(ip.rawValue)
        @unknown default:return nil
        }
        guard bytes.count==4,bytes[0] != 0,bytes[0]<224 else { return nil }
        return bytes.map(String.init).joined(separator:".")
    }
    func start(password: String, folder: URL, onStatus: @escaping (String)->Void, onFile: @escaping (URL,String)->Void, onEvent: @escaping (String)->Void = { _ in },onRunning: @escaping (Bool)->Void = { _ in }) throws {
        stop()
        let server = try NWListener(using:.tcp,on:2121)
        listener = server
        server.stateUpdateHandler = { [weak self,weak server] state in
            guard let self,let server,self.listener === server else { return }
            switch state {
            case .ready: onStatus(Self.listeningStatus());onRunning(true)
            case .failed(let error): onStatus("接收失败：\(error.localizedDescription)");onRunning(false);self.stop()
            default: break
            }
        }
        server.newConnectionHandler = { [weak self] connection in
            guard let self, self.sessions.count < 4 else { connection.cancel(); return }
            let id = UUID()
            onEvent("设备连接：\(connection.endpoint)")
            let session = FTPSession(connection:connection,queue:self.queue,folder:folder,password:password,onFile:onFile,onEvent:onEvent,onClose:{ [weak self] in self?.sessions[id] = nil })
            self.sessions[id] = session; session.start()
        }
        server.start(queue:queue)
    }
    func stop() {
        listener?.cancel(); listener = nil
        queue.async { [weak self] in
            guard let self else { return }
            let active = Array(self.sessions.values); self.sessions.removeAll()
            active.forEach { $0.close() }
        }
    }
}
private final class FTPSession {
    let connection: NWConnection, queue: DispatchQueue, folder: URL, password: String
    let onFile: (URL,String)->Void, onClose: ()->Void
    let onEvent: (String)->Void
    var buffer = Data(), userOK = false, authenticated = false, closed = false
    var passive: NWListener?, dataConnection: NWConnection?, file: FileHandle?, partial: URL?, originalName: String?
    var bytes = 0, reading = false
    init(connection: NWConnection, queue: DispatchQueue, folder: URL, password: String,onFile:@escaping(URL,String)->Void,onEvent:@escaping(String)->Void,onClose:@escaping()->Void) {
        self.connection=connection; self.queue=queue; self.folder=folder; self.password=password; self.onFile=onFile; self.onEvent=onEvent; self.onClose=onClose
    }
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .ready = state { self.reply("220 InsBirding receive-only FTP"); self.receive() }
            if case .failed = state { self.close() }
        }
        connection.start(queue:queue)
    }
    func reply(_ text: String) { onEvent("FTP 回复："+text.replacingOccurrences(of:"\r\n",with:" ")); connection.send(content:Data((text+"\r\n").utf8),completion:.contentProcessed { _ in }) }
    func receive() {
        connection.receive(minimumIncompleteLength:1,maximumLength:8192) { [weak self] data,_,done,error in
            guard let self, !self.closed else { return }
            if let data { self.buffer.append(data) }
            if self.buffer.count > 16384 { self.close(); return }
            while let range = self.buffer.range(of:Data([13,10])) {
                let line = String(decoding:self.buffer[..<range.lowerBound],as:UTF8.self)
                self.buffer.removeSubrange(..<range.upperBound); self.command(line)
            }
            if done || error != nil { self.close() } else { self.receive() }
        }
    }
    func command(_ line: String) {
        let parts = line.split(separator:" ",maxSplits:1,omittingEmptySubsequences:true)
        let verb = parts.first.map(String.init)?.uppercased() ?? "", arg = parts.count>1 ? String(parts[1]) : ""
        // Never log credentials or arbitrary command arguments.
        onEvent("客户端命令："+verb+(verb == "STOR" ? " "+String((arg as NSString).lastPathComponent.prefix(120)) : ""))
        if verb == "FEAT" { reply("211-Features\r\n UTF8\r\n EPSV\r\n211 End"); return }
        if verb == "SYST" { reply("215 UNIX Type: L8"); return }
        if verb == "USER" { userOK = arg == "1"; authenticated=false; reply("331 Password required"); return }
        if verb == "PASS" { authenticated = userOK && arg == password; reply(authenticated ? "230 Logged in" : "530 Login incorrect"); return }
        if verb == "QUIT" { reply("221 Goodbye"); queue.asyncAfter(deadline:.now()+0.2) { self.close() }; return }
        guard authenticated else { reply("530 Login first"); return }
        switch verb {
        case "SYST": reply("215 UNIX Type: L8")
        case "FEAT": reply("211-Features\r\n UTF8\r\n EPSV\r\n211 End")
        case "OPTS", "TYPE", "NOOP": reply("200 OK")
        case "PWD", "XPWD": reply("257 \"/\"")
        case "CWD", "CDUP": reply("250 Virtual receive folder")
        case "MKD", "XMKD": reply("257 \"/\"")
        case "SIZE", "MDTM": reply("550 File not available")
        case "PASV", "EPSV": preparePassive(extended:verb == "EPSV")
        case "STOR":
            guard passive != nil, file == nil else { reply("425 Use PASV first"); return }
            let name = (arg as NSString).lastPathComponent
            guard !name.isEmpty, !name.contains("\0"), ["jpg","jpeg","png"].contains((name as NSString).pathExtension.lowercased()) else { reply("553 JPEG or PNG required"); onEvent("未接收：只支持 JPEG/PNG。若相机仅拍 RAW，请改为 RAW＋JPEG 并只传 JPEG。"); return }
            let url = folder.appendingPathComponent(UUID().uuidString+".part")
            do {
                try Data().write(to:url); file = try FileHandle(forWritingTo:url)
                partial=url; originalName=name; bytes=0
                reply("150 Ready to receive"); readData()
            } catch { resetTransfer(); reply("451 Cannot create file") }
        case "ABOR": resetTransfer(); reply("226 Aborted")
        default: reply("502 Command not implemented")
        }
    }
    func preparePassive(extended: Bool) {
        guard file == nil else { reply("450 Transfer in progress"); return }
        resetTransfer()
        let localHost=FTPReceiver.localIPv4Address(connection.currentPath?.localEndpoint)
        guard extended || localHost != nil else { reply("522 IPv4 address unavailable; use EPSV");return }
        do {
            let listener = try NWListener(using:.tcp,on:.any); passive=listener
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.passive === listener else { return }
                if case .ready = state, let port=listener.port?.rawValue {
                    if extended { self.reply("229 Entering Extended Passive Mode (|||\(port)|)") }
                    else if let localHost { self.reply("227 Entering Passive Mode (\(localHost.replacingOccurrences(of:".",with:",")),\(port/256),\(port%256))") }
                }
                if case .failed = state { self.reply("425 Passive listener failed"); self.resetTransfer() }
            }
            listener.newConnectionHandler = { [weak self] c in
                guard let self, self.dataConnection == nil else { c.cancel(); return }
                // Data channel must come from the same peer as the authenticated control channel.
                if case .hostPort(let a,_) = c.endpoint, case .hostPort(let b,_) = self.connection.endpoint, a != b { c.cancel(); return }
                self.dataConnection=c; c.start(queue:self.queue); self.readData()
            }
            listener.start(queue:queue)
            queue.asyncAfter(deadline:.now()+120) { [weak self,weak listener] in
                guard let self, let listener, self.passive === listener else { return }
                self.resetTransfer(); self.reply("426 Transfer timeout")
            }
        } catch { reply("425 Cannot open data port") }
    }
    func readData() {
        guard let c=dataConnection, file != nil, !reading else { return }
        reading=true
        c.receive(minimumIncompleteLength:1,maximumLength:256*1024) { [weak self] data,_,done,error in
            guard let self, self.dataConnection === c, self.file != nil else { return }
            self.reading=false
            do {
                if let data {
                    self.bytes += data.count
                    guard self.bytes <= 128*1024*1024 else { throw CocoaError(.fileWriteOutOfSpace) }
                    try self.file?.write(contentsOf:data)
                }
                if error != nil { throw CocoaError(.fileWriteUnknown) }
                if done {
                    guard self.bytes > 0, let url=self.partial, let name=self.originalName else { throw CocoaError(.fileReadCorruptFile) }
                    try self.file?.close(); self.file=nil
                    let target=url.deletingPathExtension().appendingPathExtension((name as NSString).pathExtension)
                    try FileManager.default.moveItem(at:url,to:target)
                    self.partial=nil; self.resetTransfer(); self.reply("226 Transfer complete")
                    self.onEvent("照片接收完成：\(name) · \(self.bytes) 字节"); self.onFile(target,name)
                } else { self.readData() }
            } catch { self.resetTransfer(); self.reply("426 Transfer failed") }
        }
    }
    func resetTransfer() {
        try? file?.close(); file=nil
        if let partial { try? FileManager.default.removeItem(at:partial) }; partial=nil
        dataConnection?.cancel(); dataConnection=nil; passive?.cancel(); passive=nil; reading=false; originalName=nil
    }
    func close() {
        guard !closed else { return }; closed=true; resetTransfer(); connection.cancel(); onEvent("设备连接已关闭"); onClose()
    }
}
