import Foundation
@main struct Harness {
    static func main() throws {
        let folder=URL(fileURLWithPath:CommandLine.arguments[1])
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let receiver=FTPReceiver()
        try receiver.start(password:"test-password-only",folder:folder,onStatus:{ print($0); fflush(stdout) },onFile:{ url,name in print("COMPLETE \(name) \(url.lastPathComponent)"); fflush(stdout) })
        withExtendedLifetime(receiver) { dispatchMain() }
    }
}
