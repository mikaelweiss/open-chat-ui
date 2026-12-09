// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "OpenChatUI",
    platforms: [
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        // L0 & L1: Core engine & standards-first transports
        .library(name: "OpenChatModels", targets: ["OpenChatModels"]),
        .library(name: "OpenChatTransports", targets: ["OpenChatTransports"]),
        .library(name: "OpenChatCore", targets: ["OpenChatCore"]),

        // L2: Optional provider & data adapters
        .library(name: "OpenChatProviders", targets: ["OpenChatProviders"]),
        .library(name: "OpenChatWeatherKit", targets: ["OpenChatWeatherKit"]),

        // L3: Core SwiftUI chat experience (ChatView + ChatWorkspaceView + Tier 1 Markdown/Code)
        .library(name: "OpenChatUI", targets: ["OpenChatUI"]),

        // L4: Opt-in modular capabilities (isolated Apple framework linkage)
        .library(name: "OpenChatMath", targets: ["OpenChatMath"]),
        .library(name: "OpenChatCharts", targets: ["OpenChatCharts"]),
        .library(name: "OpenChatMaps", targets: ["OpenChatMaps"]),
        .library(name: "OpenChatCards", targets: ["OpenChatCards"]),
        .library(name: "OpenChatArtifacts", targets: ["OpenChatArtifacts"]),
        .library(name: "OpenChatVoice", targets: ["OpenChatVoice"]),
        .library(name: "OpenChatReminders", targets: ["OpenChatReminders"]),
        .library(name: "OpenChatCalendar", targets: ["OpenChatCalendar"]),
        .library(name: "OpenChatLocation", targets: ["OpenChatLocation"]),
        .library(name: "OpenChatHealth", targets: ["OpenChatHealth"]),
        .library(name: "OpenChatMCP", targets: ["OpenChatMCP"])
    ],
    targets: [
        // L0
        .target(
            name: "OpenChatModels",
            path: "ios/Sources/OpenChatModels"
        ),

        // L1
        .target(
            name: "OpenChatTransports",
            dependencies: ["OpenChatModels"],
            path: "ios/Sources/OpenChatTransports"
        ),
        .target(
            name: "OpenChatCore",
            dependencies: ["OpenChatModels", "OpenChatTransports"],
            path: "ios/Sources/OpenChatCore"
        ),

        // L2
        .target(
            name: "OpenChatProviders",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"],
            path: "ios/Sources/OpenChatProviders"
        ),
        .target(
            name: "OpenChatWeatherKit",
            dependencies: ["OpenChatModels", "OpenChatCore"],
            path: "ios/Sources/OpenChatWeatherKit"
        ),

        // L3
        .target(
            name: "OpenChatUI",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"],
            path: "ios/Sources/OpenChatUI"
        ),

        // L4
        .target(
            name: "OpenChatMath",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatMath"
        ),
        .target(
            name: "OpenChatCharts",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatCharts"
        ),
        .target(
            name: "OpenChatMaps",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatMaps"
        ),
        .target(
            name: "OpenChatCards",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatCards"
        ),
        .target(
            name: "OpenChatArtifacts",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatArtifacts"
        ),
        .target(
            name: "OpenChatVoice",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"],
            path: "ios/Sources/OpenChatVoice"
        ),
        .target(
            name: "OpenChatReminders",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatReminders"
        ),
        .target(
            name: "OpenChatCalendar",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatCalendar"
        ),
        .target(
            name: "OpenChatLocation",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatLocation"
        ),
        .target(
            name: "OpenChatHealth",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatHealth"
        ),
        .target(
            name: "OpenChatMCP",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore", "OpenChatUI"],
            path: "ios/Sources/OpenChatMCP"
        ),

        // Pure-logic Swift Testing suites
        .testTarget(
            name: "OpenChatModelsTests",
            dependencies: ["OpenChatModels"],
            path: "ios/Tests/OpenChatModelsTests"
        ),
        .testTarget(
            name: "OpenChatTransportsTests",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatProviders"],
            path: "ios/Tests/OpenChatTransportsTests"
        ),
        .testTarget(
            name: "OpenChatCoreTests",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"],
            path: "ios/Tests/OpenChatCoreTests"
        ),
        .testTarget(
            name: "OpenChatUITests",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore", "OpenChatUI"],
            path: "ios/Tests/OpenChatUITests"
        ),
        .testTarget(
            name: "OpenChatCardsTests",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI", "OpenChatMath", "OpenChatCards", "OpenChatCharts", "OpenChatMaps", "OpenChatArtifacts", "OpenChatReminders", "OpenChatCalendar", "OpenChatLocation", "OpenChatHealth", "OpenChatMCP"],
            path: "ios/Tests/OpenChatCardsTests"
        ),
        .testTarget(
            name: "OpenChatVoiceTests",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore", "OpenChatVoice"],
            path: "ios/Tests/OpenChatVoiceTests"
        )
    ]
)
