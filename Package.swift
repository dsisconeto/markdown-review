// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MarkdownReview",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MarkdownReview", targets: ["MarkdownReview"]),
        .executable(name: "markdown-review", targets: ["ReviewCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.6.0"),
    ],
    targets: [
        .target(name: "ReviewCore", dependencies: [.product(name: "Markdown", package: "swift-markdown")]),
        .executableTarget(name: "MarkdownReview", dependencies: ["ReviewCore"], resources: [.process("Resources")]),
        .executableTarget(name: "ReviewCLI", dependencies: ["ReviewCore"]),
        .testTarget(name: "ReviewCoreTests", dependencies: ["ReviewCore"]),
        .testTarget(name: "MarkdownReviewTests", dependencies: ["MarkdownReview", "ReviewCore"]),
    ]
)
