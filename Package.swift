// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MobileInstaller",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MobileInstaller", targets: ["MobileInstaller"])
    ],
    targets: [
        .executableTarget(
            name: "MobileInstaller",
            path: "Sources/MobileInstaller",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
