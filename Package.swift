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
            name: "OpenChatModels"
        ),

        // L1
        .target(
            name: "OpenChatTransports",
            dependencies: ["OpenChatModels"]
        ),
        .target(
            name: "OpenChatCore",
            dependencies: ["OpenChatModels", "OpenChatTransports"]
        ),

        // L2
        .target(
            name: "OpenChatProviders",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"]
        ),
        .target(
            name: "OpenChatWeatherKit",
            dependencies: ["OpenChatModels", "OpenChatCore"]
        ),

        // L3
        .target(
            name: "OpenChatUI",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"]
        ),

        // L4
        .target(
            name: "OpenChatMath",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"]
        ),
        .target(
            name: "OpenChatCharts",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"]
        ),
        .target(
            name: "OpenChatMaps",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"]
        ),
        .target(
            name: "OpenChatCards",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"]
        ),
        .target(
            name: "OpenChatArtifacts",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"]
        ),
        .target(
            name: "OpenChatVoice",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"]
        ),
        .target(
            name: "OpenChatReminders",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"]
        ),
        .target(
            name: "OpenChatCalendar",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"]
        ),
        .target(
            name: "OpenChatLocation",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"]
        ),
        .target(
            name: "OpenChatHealth",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI"]
        ),
        .target(
            name: "OpenChatMCP",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore", "OpenChatUI"]
        ),

        // Pure-logic Swift Testing suites
        .testTarget(
            name: "OpenChatModelsTests",
            dependencies: ["OpenChatModels"]
        ),
        .testTarget(
            name: "OpenChatTransportsTests",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatProviders"]
        ),
        .testTarget(
            name: "OpenChatCoreTests",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore"]
        ),
        .testTarget(
            name: "OpenChatUITests",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore", "OpenChatUI"]
        ),
        .testTarget(
            name: "OpenChatCardsTests",
            dependencies: ["OpenChatModels", "OpenChatCore", "OpenChatUI", "OpenChatMath", "OpenChatCards", "OpenChatCharts", "OpenChatMaps", "OpenChatArtifacts", "OpenChatReminders", "OpenChatCalendar", "OpenChatLocation", "OpenChatHealth", "OpenChatMCP"]
        ),
        .testTarget(
            name: "OpenChatVoiceTests",
            dependencies: ["OpenChatModels", "OpenChatTransports", "OpenChatCore", "OpenChatVoice"]
        )
    ]
)
