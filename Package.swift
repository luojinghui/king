// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FileOne",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "FileOne", targets: ["FileOne"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0")
    ],
    targets: [
        .target(
            name: "FileOneCore",
            dependencies: [.product(name: "Markdown", package: "swift-markdown")],
            path: "Sources/FileOneCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "KingServices",
            dependencies: ["FileOneCore"],
            path: "Sources/KingServices",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "FileOne",
            dependencies: ["FileOneCore", "KingServices"],
            path: "Sources/FileOne",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "KingServicesTests",
            dependencies: ["KingServices"],
            path: "Tests/KingServicesTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "FileOneCoreTests",
            dependencies: ["FileOneCore"],
            path: "Tests/FileOneCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
