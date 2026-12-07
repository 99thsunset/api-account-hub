// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "APIAccountHub",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "APIAccountHub", targets: ["APIAccountHub"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .executableTarget(
            name: "APIAccountHub",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            resources: [.process("Resources")],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"], .when(platforms: [.macOS]))
            ]
        ),
        .testTarget(name: "APIAccountHubTests", dependencies: ["APIAccountHub"])
    ]
)
