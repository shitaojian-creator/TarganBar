// swift-tools-version: 5.9
// TarganBar - Original macOS Notch Utility & Low-Power Mouse Engine

import PackageDescription

let package = Package(
    name: "TarganBar",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "TarganBar", targets: ["TarganBar"])
    ],
    dependencies: [
        // MIT Licensed terminal emulator & NotchKit morphing engine
        .package(path: "Vendor/SwiftTerm"),
        .package(path: "Vendor/NotchKit")
    ],
    targets: [
        .executableTarget(
            name: "TarganBar",
            dependencies: [
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "NotchKit", package: "NotchKit")
            ],
            path: "Sources/TarganBar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreImage"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("IOKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Network")
            ]
        ),
        .testTarget(
            name: "TarganBarTests",
            dependencies: ["TarganBar"],
            path: "Tests/TarganBarTests"
        )
    ]
)
