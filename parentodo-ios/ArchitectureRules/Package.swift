// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ArchitectureRules",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(
            url: "https://github.com/swiftlang/swift-syntax.git",
            "602.0.0"..<"603.0.0"
        )
    ],
    targets: [
        .executableTarget(
            name: "architecture-check",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax")
            ]
        ),
        .testTarget(
            name: "ArchitectureRulesTests",
            dependencies: ["architecture-check"]
        )
    ]
)
