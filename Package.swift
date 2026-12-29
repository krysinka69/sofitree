// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Sofitree",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CScan", cSettings: [.unsafeFlags(["-O3"])]),
        .executableTarget(name: "Sofitree", dependencies: ["CScan"]),
        .executableTarget(name: "scantool", dependencies: ["CScan"]),
    ]
)
