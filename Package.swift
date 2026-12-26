// swift-tools-version: 5.9
import PackageDescription

let package = Package(name: "ToolboxCore", platforms: [.macOS(.v13), .iOS(.v17)], targets: [
    .target(name: "ToolboxCore", path: "Core", resources: [.copy("OpticalGlass.txt")]),
    .testTarget(name: "ToolboxCoreTests", dependencies: ["ToolboxCore"], path: "Tests")
])
