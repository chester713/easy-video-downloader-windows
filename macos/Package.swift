// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "EasyVideoDownloader",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "EasyVideoDownloader", targets: ["EasyVideoDownloader"]),
        .library(name: "EasyVideoDownloaderKit", targets: ["EasyVideoDownloaderKit"]),
    ],
    targets: [
        .target(
            name: "EasyVideoDownloaderKit",
            path: "Sources/EasyVideoDownloaderKit"
        ),
        .executableTarget(
            name: "EasyVideoDownloader",
            dependencies: ["EasyVideoDownloaderKit"],
            path: "Sources/EasyVideoDownloader"
        ),
        .testTarget(
            name: "EasyVideoDownloaderKitTests",
            dependencies: ["EasyVideoDownloaderKit"],
            path: "Tests/EasyVideoDownloaderKitTests"
        ),
    ]
)
