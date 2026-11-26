// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "SummrCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SummrCore", targets: ["SummrCore"])
    ],
    targets: [
        .target(name: "SummrCore"),
        .testTarget(
            name: "SummrCoreTests",
            dependencies: ["SummrCore"],
            resources: [.copy("Fixtures")],
        ),
    ]
)
