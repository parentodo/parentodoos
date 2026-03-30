// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ArchitectureRules",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(
            url: "https://github.com/swiftlang/swift-syntax.git",
            "600.0.0"..<"700.0.0"
        )
    ],
    targets: [
        .executableTarget(
            name: "architecture-check",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]
        )
    ]
)
