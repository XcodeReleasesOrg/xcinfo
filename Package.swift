// swift-tools-version:6.4

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "xcinfo",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(
            name: "xcinfo",
            targets: ["xcinfo"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
        .package(url: "https://github.com/onevcat/Rainbow", from: "4.2.2"),
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.17.2"),
        .package(url: "https://github.com/saagarjha/unxip", from: "3.3.0"),
        .package(url: "https://github.com/XcodeReleasesOrg/XcodeReleases.git", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "XCIFoundation",
            dependencies: ["Rainbow"],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "XCInfoTUI",
            dependencies: [
                .product(name: "Dependencies", package: "swift-dependencies"),
                "XCIFoundation",
                "xcinfoCore",
                .product(name: "XcodeReleases", package: "XcodeReleases"),
            ],
            swiftSettings: swiftSettings
        ),
        .executableTarget(
            name: "xcinfo",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                "XCInfoTUI",
                "xcinfoCore",
                "XCIFoundation",
            ],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "xcinfoCore",
            dependencies: [
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
                "OlympUs",
                "XCIFoundation",
                .product(name: "libunxip", package: "unxip"),
                .product(name: "XcodeReleases", package: "XcodeReleases"),
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "xcinfoCoreTests",
            dependencies: [
                "xcinfo",
                "xcinfoCore",
                "XCInfoTUI",
                "OlympUs",
                "XCIFoundation",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesTestSupport", package: "swift-dependencies"),
                .product(name: "XcodeReleases", package: "XcodeReleases"),
            ],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "OlympUs",
            dependencies: ["XCIFoundation"],
            swiftSettings: swiftSettings
        ),
    ]
)
