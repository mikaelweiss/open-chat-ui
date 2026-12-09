package dev.openchatui.harness

import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import dev.openchatui.core.ChatWorkspaceCommand
import dev.openchatui.ui.conversation.ChatShellChrome
import dev.openchatui.ui.conversation.ChatView
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.OpenChatThemeOverride
import dev.openchatui.ui.foundation.canvasColor
import dev.openchatui.ui.foundation.mutedTextColor
import dev.openchatui.ui.workspace.ChatWorkspaceView
import dev.openchatui.ui.workspace.WorkspaceBottomBar
import dev.openchatui.ui.workspace.WorkspaceShellOptions
import dev.openchatui.ui.workspace.WorkspaceTab
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlin.coroutines.cancellation.CancellationException

/** Pins the active theme, rebuilds the scenario whenever it changes, and hosts the Harness sheets. */
@Composable
fun HarnessRoot(model: HarnessModel) {
    val context = LocalContext.current.applicationContext
    var build by remember { mutableStateOf<HarnessBuild?>(null) }

    LaunchedEffect(model.buildId) {
        build?.close()
        build = null
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        try {
            build = ScenarioFactory.make(context, model.scenario, model.liveConnection, model.permissions, scope, model::openSettings)
        } catch (error: CancellationException) {
            // A newer scenario switch cancelled this one; don't let the stale build win.
            scope.cancel()
            throw error
        }
    }
    DisposableEffect(Unit) {
        onDispose { build?.close() }
    }

    OpenChatThemeOverride(model.theme(isSystemInDarkTheme())) {
        val theme = LocalChatTheme.current
        Box(Modifier.fillMaxSize().background(theme.canvasColor)) {
            val current = build
            if (current != null) {
                key(model.buildId) { HarnessScenarioView(current, model) }
            } else {
                CircularProgressIndicator(color = theme.mutedTextColor, modifier = Modifier.align(Alignment.Center))
            }
        }
        when (model.activeSheet) {
            HarnessModel.Sheet.Settings -> HarnessSettingsSheet(model, onDismiss = { model.activeSheet = null })
            HarnessModel.Sheet.Live -> LiveSettingsSheet(model, onDismiss = { model.activeSheet = null })
            null -> Unit
        }
    }
}

/** The chat for one build: the workspace shell, or the seeded Incognito chat until the person leaves it. */
@Composable
private fun HarnessScenarioView(build: HarnessBuild, model: HarnessModel) {
    val isIncognito by build.workspace.isIncognito.collectAsState()
    val focusManager = LocalFocusManager.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val incognito = build.incognitoSession
    if (incognito != null && isIncognito) {
        ChatView(
            session = incognito,
            configuration = build.configuration,
            shellChrome = ChatShellChrome(
                workspace = build.workspace,
                options = WorkspaceShellOptions.Full,
                openSidebar = {
                    focusManager.clearFocus(force = true)
                    keyboardController?.hide()
                    model.opensSidebarAfterIncognito = true
                    build.workspace.send(ChatWorkspaceCommand.ExitIncognito)
                },
                bottomBar = {
                    WorkspaceBottomBar(selection = WorkspaceTab.Chats, onSelect = { tab ->
                        if (tab != WorkspaceTab.Chats) {
                            model.tabAfterIncognito = tab
                            build.workspace.send(ChatWorkspaceCommand.ExitIncognito)
                        }
                    })
                },
            ),
        )
    } else {
        val mock = build.scenario.mockScenario
        val isInitialLaunch = incognito == null
        ChatWorkspaceView(
            workspace = build.workspace,
            configuration = build.configuration,
            options = WorkspaceShellOptions.Full,
            isSidebarInitiallyOpen = mock.isSidebarOpen || model.opensSidebarAfterIncognito,
            initialTab = model.tabAfterIncognito,
            initialDraftAttachments = if (isInitialLaunch) build.draftAttachments else emptyList(),
            initialDrawer = if (isInitialLaunch) ScenarioFactory.initialDrawer(build.scenario) else null,
            initialSelectedPhotoIds = if (isInitialLaunch) build.selectedPhotoIds else emptyList(),
        )
    }
}
