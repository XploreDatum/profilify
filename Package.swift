// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Profilify",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Profilify", targets: ["Profilify"]),
        .library(name: "ProfilesCore", targets: ["ProfilesCore"]),
    ],
    targets: [
        .target(name: "ProfilesCore"),
        .executableTarget(name: "Profilify", dependencies: ["ProfilesCore"]),
        .testTarget(name: "ProfilesCoreTests", dependencies: ["ProfilesCore"]),
    ]
)
