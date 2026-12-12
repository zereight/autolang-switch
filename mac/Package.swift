// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Autolang",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "AutolangCore", targets: ["AutolangCore"]),
        .executable(name: "autolang", targets: ["autolang"]),
    ],
    targets: [
        .target(name: "AutolangCore"),
        .executableTarget(name: "autolang", dependencies: ["AutolangCore"]),
        .executableTarget(name: "autolang-bench", dependencies: ["AutolangCore"]),
        .executableTarget(name: "AutolangApp", dependencies: ["AutolangCore"]),
        .testTarget(name: "AutolangCoreTests", dependencies: ["AutolangCore"]),
        .testTarget(name: "AutolangAppTests", dependencies: ["AutolangApp", "AutolangCore"]),
    ]
)
