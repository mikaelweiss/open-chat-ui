// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "OpenChatCheck",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "openchat-check", targets: ["OpenChatCheck"])
    ],
    targets: [
        .executableTarget(name: "OpenChatCheck")
    ]
)
