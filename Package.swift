// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Gee",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Gee", targets: ["Gee"])
    ],
    targets: [
        .executableTarget(
            name: "Gee",
            path: "Sources/Gee",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
