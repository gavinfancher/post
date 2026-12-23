// swift-tools-version: 6.0
// post: a native macOS client for Gmail, built on the Gmail API and nothing else.
//   PostKit  the Gmail API, MIME parsing and building, and the privacy filters (no UI, fully tested)
//   Post     the SwiftUI app
import PackageDescription

let package = Package(
    name: "Post",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Post", targets: ["Post"]),
        .library(name: "PostKit", targets: ["PostKit"]),
    ],
    targets: [
        .target(
            name: "PostKit",
            path: "Sources/PostKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Post",
            dependencies: ["PostKit"],
            path: "Sources/Post",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "PostTests",
            dependencies: ["Post", "PostKit"],
            path: "Tests/PostTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "PostKitTests",
            dependencies: ["PostKit"],
            path: "Tests/PostKitTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
