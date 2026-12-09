package dev.openchatui.harness

import androidx.activity.compose.BackHandler
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ViewSidebar
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.SettingsInputAntenna
import androidx.compose.material.icons.outlined.Textsms
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import dev.openchatui.transports.MockScenario
import dev.openchatui.ui.foundation.DisclosureChevron
import dev.openchatui.ui.foundation.OpenChatSheet
import dev.openchatui.ui.foundation.SelectionCheckmark
import dev.openchatui.ui.foundation.SheetDivider
import dev.openchatui.ui.foundation.SheetRow
import dev.openchatui.ui.foundation.SheetScaffold
import dev.openchatui.ui.foundation.SheetSection

/** Harness settings: jump to any scenario in one tap, or set up a live endpoint. */
@Composable
fun HarnessSettingsSheet(model: HarnessModel, onDismiss: () -> Unit) {
    var showsLive by remember { mutableStateOf(false) }
    OpenChatSheet(onDismiss = onDismiss, fullHeight = showsLive) {
        if (showsLive) {
            BackHandler { showsLive = false }
            LiveSettingsContent(model, isPushed = true, onClose = { showsLive = false }, onFinished = onDismiss)
        } else {
            SheetScaffold(title = "Settings", onClose = onDismiss) {
                SheetSection {
                    SheetRow(
                        title = "Live endpoint and audio",
                        icon = HarnessScenario.Live.icon,
                        subtitle = model.liveConnection?.summary ?: "Using sample data",
                        onClick = { showsLive = true },
                    ) { DisclosureChevron() }
                }
                SheetSection(title = "Scenarios", footer = "Switching reloads the app with that scenario's sample chats.") {
                    HarnessScenario.allCases.forEachIndexed { index, scenario ->
                        if (index > 0) SheetDivider()
                        val isSelected = scenario == model.scenario
                        SheetRow(
                            title = scenario.title,
                            modifier = Modifier.semantics { selected = isSelected },
                            icon = scenario.icon,
                            subtitle = "--es scenario ${scenario.name}",
                            onClick = { model.switchTo(scenario) },
                        ) { SelectionCheckmark(isSelected) }
                    }
                }
            }
        }
    }
}

private val HarnessScenario.icon: ImageVector
    get() = when (this) {
        is HarnessScenario.Mock -> when (scenario) {
            MockScenario.Empty -> Icons.Outlined.ChatBubbleOutline
            MockScenario.Incognito -> Icons.Outlined.VisibilityOff
            MockScenario.ActiveThread -> Icons.Outlined.Textsms
            MockScenario.CameraDrawer -> Icons.Outlined.PhotoCamera
            MockScenario.PhotosDrawer -> Icons.Outlined.PhotoLibrary
            MockScenario.AllCards -> Icons.Outlined.GridView
            MockScenario.ToolApproval -> Icons.Outlined.VerifiedUser
            MockScenario.ArtifactsAndFiles -> Icons.Outlined.Description
            MockScenario.WorkspaceShell -> Icons.AutoMirrored.Outlined.ViewSidebar
        }
        HarnessScenario.Live -> Icons.Outlined.SettingsInputAntenna
    }
