// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "InsBirdingCore", platforms: [.macOS(.v14), .iOS(.v17)], products: [.library(name: "InsBirdingCore", targets: ["InsBirdingCore"])], targets: [.target(name: "InsBirdingCore", path: "Core"), .testTarget(name: "InsBirdingCoreTests", dependencies: ["InsBirdingCore"], path: "Tests", resources: [.copy("Fixtures")])])
