// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MetaScope",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MetaScopeCore",
            targets: ["MetaScopeCore"]
        ),
        .executable(
            name: "MetaScope",
            targets: ["MetaScope"]
        )
    ],
    targets: [
        .target(
            name: "MetaScopeCore",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .executableTarget(
            name: "MetaScope",
            dependencies: ["MetaScopeCore"]
        ),
        .testTarget(
            name: "MetaScopeCoreTests",
            dependencies: ["MetaScopeCore"]
        )
    ]
)
