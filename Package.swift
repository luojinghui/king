// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FileOne",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "FileOne", targets: ["FileOne"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")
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
            dependencies: ["FileOneCore", "KingServices", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/FileOne",
            swiftSettings: [.swiftLanguageMode(.v5)],
            // Sparkle.framework is embedded in King.app/Contents/Frameworks by scripts/bundle.sh.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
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
