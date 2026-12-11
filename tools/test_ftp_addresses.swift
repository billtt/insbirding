import Foundation
import Network

@main struct FTPAddressTests {
    static func main() {
        typealias Address=FTPReceiver.LocalAddress
        let wifi=Address(interface:"en0",address:"192.0.2.10")
        let hotspot=Address(interface:"bridge100",address:"198.51.100.1")
        func addresses(_ values:[Address])->[String] { FTPReceiver.usableAddresses(values).map(\.address) }
        precondition(addresses([wifi])==[wifi.address])
        precondition(addresses([hotspot])==[hotspot.address])
        precondition(addresses([wifi,hotspot])==[hotspot.address,wifi.address])
        precondition(addresses([Address(interface:"bridge42",address:"10.42.0.5")])==["10.42.0.5"])
        precondition(addresses([Address(interface:"ap1",address:hotspot.address),hotspot])==[hotspot.address])
        let rejected=[Address(interface:"pdp_ip0",address:"10.1.1.5"),Address(interface:"utun2",address:"198.51.100.2"),
            Address(interface:"awdl0",address:"169.254.1.1"),Address(interface:"lo0",address:"127.0.0.1",isLoopback:true),
            Address(interface:"en1",address:"192.0.2.30",isUp:false),Address(interface:"en2",address:"0.0.0.0"),
            Address(interface:"en3",address:"224.0.0.1"),Address(interface:"en4",address:"not-an-address")]
        precondition(addresses(rejected).isEmpty)
        precondition(FTPReceiver.localIPv4Address(.hostPort(host:"198.51.100.1",port:2121))=="198.51.100.1")
        precondition(FTPReceiver.localIPv4Address(.hostPort(host:"127.0.0.1",port:2121))=="127.0.0.1")
        precondition(FTPReceiver.localIPv4Address(.hostPort(host:"::ffff:198.51.100.1",port:2121))=="198.51.100.1")
        precondition(FTPReceiver.localIPv4Address(.hostPort(host:"fe80::1",port:2121))==nil)
        precondition(FTPReceiver.localIPv4Address(nil)==nil)
        precondition(FTPReceiver.localIPv4Address(.hostPort(host:"0.0.0.0",port:2121))==nil)
        print("PASS: 12 Wi-Fi/hotspot, interface filtering, multihomed and PASV endpoint checks")
    }
}
