// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Hearthlight",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Hearthlight", targets: ["Hearthlight"])
    ],
    targets: [
        .target(
            name: "HearthlightCore",
            path: "Sources/HearthlightCore",
            swiftSettings: [.unsafeFlags(["-Ounchecked"], .when(configuration: .release))]
        ),
        .executableTarget(
            name: "Hearthlight",
            dependencies: ["HearthlightCore"],
            path: "Sources/Hearthlight",
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "HearthlightCoreTests",
            dependencies: ["HearthlightCore"],
            path: "Tests/HearthlightCoreTests"
        ),
    ]
)
