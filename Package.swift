// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SwiftTune",
    platforms: [.macOS(.v14)],
    products: [.library(name: "SwiftTuneCore", targets: ["SwiftTuneCore"]),
               .executable(name: "SwiftTune", targets: ["SwiftTune"])],
    targets: [
        .target(name: "SwiftTuneCore"),
        .executableTarget(name: "SwiftTune", dependencies: ["SwiftTuneCore"]),
        .testTarget(name: "SwiftTuneTests", dependencies: ["SwiftTuneCore", "SwiftTune"])
    ]
)
