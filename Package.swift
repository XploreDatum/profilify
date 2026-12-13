// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Profilify",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Profilify", targets: ["Profilify"]),
        .library(name: "ProfilesCore", targets: ["ProfilesCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .target(name: "ProfilesCore"),
        .executableTarget(
            name: "Profilify",
            dependencies: ["ProfilesCore", .product(name: "Sparkle", package: "Sparkle")],
            // scripts/build.sh copies Sparkle.framework into Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "ProfilesCoreTests", dependencies: ["ProfilesCore"]),
    ]
)
