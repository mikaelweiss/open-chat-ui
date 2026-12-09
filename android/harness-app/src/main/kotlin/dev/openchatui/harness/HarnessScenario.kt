package dev.openchatui.harness

import dev.openchatui.transports.MockScenario

/** Every screen the Harness can launch into: the deterministic mock scenarios plus live mode. */
sealed interface HarnessScenario {
    data class Mock(val scenario: MockScenario) : HarnessScenario

    data object Live : HarnessScenario

    /** The `scenario` extra value, matching `docs/harness.md`. */
    val name: String
        get() = when (this) {
            is Mock -> scenario.rawValue
            Live -> "live"
        }

    val title: String
        get() = when (this) {
            is Mock -> when (scenario) {
                MockScenario.Empty -> "Empty chat"
                MockScenario.Incognito -> "Incognito"
                MockScenario.ActiveThread -> "Active thread"
                MockScenario.CameraDrawer -> "Camera drawer"
                MockScenario.PhotosDrawer -> "Photos drawer"
                MockScenario.AllCards -> "All cards"
                MockScenario.ToolApproval -> "Tool approval"
                MockScenario.ArtifactsAndFiles -> "Artifacts and files"
                MockScenario.WorkspaceShell -> "Sidebar"
            }
            Live -> "Live endpoint"
        }

    /** The mock fixtures behind this scenario. Live mode starts from an empty chat. */
    val mockScenario: MockScenario
        get() = when (this) {
            is Mock -> scenario
            Live -> MockScenario.Empty
        }

    companion object {
        val allCases: List<HarnessScenario> = MockScenario.entries.map(::Mock) + Live

        /** Missing or unknown names open the empty chat. */
        fun fromName(name: String?): HarnessScenario {
            val normalized = name?.trim()?.lowercase() ?: return Mock(MockScenario.Empty)
            if (normalized == "live") return Live
            return MockScenario.fromRawValue(normalized)?.let(::Mock) ?: Mock(MockScenario.Empty)
        }
    }
}

/** The optional `appearance` extra. `null` follows the system setting. */
enum class HarnessAppearance {
    Light,
    Dark;

    companion object {
        fun fromName(name: String?): HarnessAppearance? = when (name?.trim()?.lowercase()) {
            "light" -> Light
            "dark" -> Dark
            else -> null
        }
    }
}

/**
 * What one launch intent asked for. A missing scenario keeps the current one; a missing appearance
 * follows the system, the same as relaunching the iOS Harness without `--appearance`.
 *
 * `adb shell am start -n dev.openchatui.harness/.MainActivity
 * --es scenario all-cards --es appearance dark` maps to `scenario = "all-cards"`, `appearance = "dark"`.
 */
data class HarnessLaunchOptions(val scenario: HarnessScenario?, val appearance: HarnessAppearance?) {
    companion object {
        const val SCENARIO_EXTRA = "scenario"
        const val APPEARANCE_EXTRA = "appearance"

        /** `null` when the intent carries neither extra, for example a tap on the launcher icon. */
        fun from(extra: (String) -> String?): HarnessLaunchOptions? {
            val scenario = extra(SCENARIO_EXTRA)
            val appearance = extra(APPEARANCE_EXTRA)
            if (scenario == null && appearance == null) return null
            return HarnessLaunchOptions(scenario?.let(HarnessScenario::fromName), HarnessAppearance.fromName(appearance))
        }
    }
}
