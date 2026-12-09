package dev.openchatui.harness

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import dev.openchatui.models.ChatTheme
import dev.openchatui.transports.ChatEndpoint
import dev.openchatui.transports.MockScenario
import dev.openchatui.ui.foundation.RuntimePermissionRequester
import dev.openchatui.ui.foundation.theme
import dev.openchatui.ui.workspace.WorkspaceTab
import dev.openchatui.voice.AudioConfiguration

/** A real endpoint and audio setup chosen in the Live settings sheet. Kept in memory only. */
class LiveConnection(val endpoint: ChatEndpoint, val audio: AudioConfiguration, val summary: String)

/** Which scenario is on screen and which Harness sheet is open. Presentation state only. */
class HarnessModel(
    scenario: HarnessScenario,
    appearanceOverride: HarnessAppearance?,
    /** Shows the system permission prompt for the calendar, location, and microphone connectors. */
    val permissions: RuntimePermissionRequester,
) {
    enum class Sheet { Settings, Live }

    var scenario: HarnessScenario by mutableStateOf(scenario)
        private set
    var liveConnection: LiveConnection? by mutableStateOf(null)
        private set

    /** Optional `appearance` extra. `null` follows the system setting. */
    var appearanceOverride: HarnessAppearance? by mutableStateOf(appearanceOverride)

    /** Changes whenever the root should be rebuilt from scratch. */
    var buildId: Int by mutableIntStateOf(0)
        private set
    var activeSheet: Sheet? by mutableStateOf(if (scenario == HarnessScenario.Live) Sheet.Live else null)

    /** Set when the person opens the sidebar from Incognito, so the shell opens with it showing. */
    var opensSidebarAfterIncognito: Boolean by mutableStateOf(false)

    /** Set when the person picks a tab from Incognito, so the shell opens on that tab. */
    var tabAfterIncognito: WorkspaceTab by mutableStateOf(WorkspaceTab.Chats)

    /** The brand theme for the override, or for the system mode when there is none. */
    fun theme(isSystemInDarkTheme: Boolean): ChatTheme {
        val isDark = when (appearanceOverride) {
            HarnessAppearance.Light -> false
            HarnessAppearance.Dark -> true
            null -> isSystemInDarkTheme
        }
        return ScenarioFactory.brand.theme(isDark)
    }

    /** Applies a launch intent. A missing scenario keeps the current one. */
    fun apply(options: HarnessLaunchOptions) {
        appearanceOverride = options.appearance
        options.scenario?.let(::switchTo)
    }

    fun switchTo(scenario: HarnessScenario) {
        this.scenario = scenario
        opensSidebarAfterIncognito = false
        tabAfterIncognito = WorkspaceTab.Chats
        buildId += 1
        activeSheet = if (scenario == HarnessScenario.Live && liveConnection == null) Sheet.Live else null
    }

    fun connect(connection: LiveConnection) {
        liveConnection = connection
        scenario = HarnessScenario.Live
        buildId += 1
        activeSheet = null
    }

    fun useSampleData() {
        liveConnection = null
        switchTo(HarnessScenario.Mock(MockScenario.Empty))
    }

    fun openSettings() {
        activeSheet = Sheet.Settings
    }
}
