pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "OpenChatUI"

// L0
include(":openchat-models")
// L1
include(":openchat-transports")
include(":openchat-core")
// L2
include(":openchat-providers")
// L3
include(":openchat-ui")
// L4: opt-in capabilities. Each module links only its own permissions, so hosts include only what they use.
include(":openchat-math")
include(":openchat-charts")
include(":openchat-maps")
include(":openchat-cards")
include(":openchat-artifacts")
include(":openchat-voice")
include(":openchat-reminders")
include(":openchat-calendar")
include(":openchat-location")
include(":openchat-health")
include(":openchat-mcp")
// L5: demo and verification harness.
include(":harness-app")
