// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Fresco",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Fresco", targets: ["Fresco"])
    ],
    targets: [
        .target(
            name: "CFrescoAtomics",
            path: "Sources/CFrescoAtomics"
        ),
        .target(
            name: "FrescoCore",
            dependencies: ["CFrescoAtomics"],
            path: "Sources/FrescoCore",
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Fresco",
            dependencies: ["FrescoCore"],
            path: "Sources/Fresco",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "FrescoCheck",
            dependencies: ["FrescoCore"],
            path: "Sources/FrescoCheck",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
