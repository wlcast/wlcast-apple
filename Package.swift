// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WlcastApple",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
    ],
    products: [
        .library(
            name: "WlcastAppleKit",
            targets: ["WlcastAppleKit"]
        ),
        .executable(
            name: "WlcastAppleApp",
            targets: ["WlcastAppleApp"]
        ),
    ],
    dependencies: [
        .package(path: "Vendor/WlcastFFI"),
    ],
    targets: [
        .target(
            name: "WlcastAppleKit",
            dependencies: [
                .product(name: "WlcastFFI", package: "WlcastFFI"),
            ],
            path: "Sources/WlcastAppleKit"
        ),
        .executableTarget(
            name: "WlcastAppleApp",
            dependencies: ["WlcastAppleKit"],
            path: "Sources/WlcastAppleApp"
        ),
        .testTarget(
            name: "WlcastAppleKitTests",
            dependencies: ["WlcastAppleKit"],
            path: "Tests/WlcastAppleKitTests"
        ),
    ]
)
