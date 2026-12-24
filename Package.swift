// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MDPreviewer",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "MarkdownCore", targets: ["MarkdownCore"]),
        .executable(name: "MDPreviewer", targets: ["MDPreviewerApp"]),
        .executable(name: "MDQuickLook", targets: ["MDQuickLookExtension"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
    ],
    targets: [
        .target(
            name: "MarkdownCore",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown"),
            ]
        ),
        .executableTarget(
            name: "MDPreviewerApp",
            dependencies: ["MarkdownCore"]
        ),
        .executableTarget(
            name: "MDQuickLookExtension",
            dependencies: ["MarkdownCore"],
            swiftSettings: [
                .unsafeFlags(["-parse-as-library", "-application-extension"]),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Quartz"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("WebKit"),
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"]),
            ]
        ),
        .testTarget(
            name: "MarkdownCoreTests",
            dependencies: ["MarkdownCore"]
        ),
    ]
)
