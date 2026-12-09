package dev.openchatui.harness

import android.content.Context
import dev.openchatui.artifacts.registerArtifacts
import dev.openchatui.calendar.registerCalendar
import dev.openchatui.cards.registerStandardCards
import dev.openchatui.charts.registerCharts
import dev.openchatui.core.ChatCapability
import dev.openchatui.core.ChatSession
import dev.openchatui.core.ChatWorkspace
import dev.openchatui.core.ChatWorkspaceCommand
import dev.openchatui.core.InMemoryConversationStore
import dev.openchatui.health.registerHealth
import dev.openchatui.location.registerLocation
import dev.openchatui.maps.registerMaps
import dev.openchatui.math.registerMath
import dev.openchatui.mcp.registerMcpApps
import dev.openchatui.models.CapabilityId
import dev.openchatui.models.ChatAttachment
import dev.openchatui.models.ConnectorDescriptor
import dev.openchatui.models.ModelDescriptor
import dev.openchatui.models.OpenChatBrandConfig
import dev.openchatui.models.ReasoningEffort
import dev.openchatui.reminders.registerReminders
import dev.openchatui.transports.ChatAuth
import dev.openchatui.transports.ChatEndpoint
import dev.openchatui.transports.MockScenario
import dev.openchatui.transports.MockTransport
import dev.openchatui.transports.WireFormat
import dev.openchatui.ui.conversation.ComposerDrawer
import dev.openchatui.ui.foundation.CapabilityViewRegistry
import dev.openchatui.ui.foundation.OpenChatConfiguration
import dev.openchatui.ui.foundation.PreviewPhotoSample
import dev.openchatui.ui.foundation.RuntimePermissionRequester
import dev.openchatui.voice.AudioConfiguration
import dev.openchatui.voice.VoiceController
import dev.openchatui.voice.registerVoice
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.withContext

/** Everything one launch of a scenario needs, built fresh each time the scenario changes. */
class HarnessBuild(
    val scenario: HarnessScenario,
    val configuration: OpenChatConfiguration,
    val workspace: ChatWorkspace,
    val voice: VoiceController,
    /** The seeded Incognito chat, shown until the person leaves Incognito. */
    val incognitoSession: ChatSession?,
    /** Composer attachments on launch. The photos drawer uses rendered sample photos. */
    val draftAttachments: List<ChatAttachment>,
    /** Sample photos already selected in the photos drawer on launch. */
    val selectedPhotoIds: List<String>,
    /** Runs this build's workspace and sessions. Cancelled when the build is replaced. */
    private val scope: CoroutineScope,
) {
    fun close() {
        voice.stopSpeaking()
        scope.cancel()
    }
}

/** Wires OpenChatUI, every opt-in capability, and the mock or live transport. No app logic lives here. */
object ScenarioFactory {
    val brand: OpenChatBrandConfig = OpenChatBrandConfig(appName = "OpenChat", assistantName = "OpenChat")

    private val mockModels = listOf(
        ModelDescriptor(
            id = "mock-standard",
            displayName = "Standard",
            summary = "Fast answers for everyday questions",
            supportsReasoning = true,
            supportsImages = true,
            supportsFiles = true,
            defaultReasoningEffort = ReasoningEffort.Medium,
        ),
        ModelDescriptor(
            id = "mock-deep",
            displayName = "Deep",
            summary = "Takes longer and works through hard problems",
            supportsReasoning = true,
            supportsImages = true,
            supportsFiles = true,
            defaultReasoningEffort = ReasoningEffort.High,
        ),
        ModelDescriptor(
            id = "mock-quick",
            displayName = "Quick",
            summary = "Shortest replies for simple tasks",
            supportsImages = true,
        ),
    )

    // Android has no system reminders or health store wired up yet, so those two connectors say so
    // instead of looking ready. Their capabilities still register and answer with the same message.
    private val connectors = listOf(
        ConnectorDescriptor(CapabilityId.REMINDERS, "Reminders", "Not set up in this app", "checklist", ConnectorDescriptor.Kind.PlatformFramework, isEnabled = false),
        ConnectorDescriptor(CapabilityId.CALENDAR, "Calendar", "Check your schedule and add events", "calendar", ConnectorDescriptor.Kind.PlatformFramework, isEnabled = true),
        ConnectorDescriptor(CapabilityId.LOCATION, "Location", "Use your current location for nearby answers", "location", ConnectorDescriptor.Kind.PlatformFramework, isEnabled = true),
        ConnectorDescriptor(CapabilityId.HEALTH, "Health", "Not set up in this app", "heart", ConnectorDescriptor.Kind.PlatformFramework, isEnabled = false),
    )

    /** The mock endpoint is never contacted; `MockTransport` answers every request. */
    private val mockEndpoint = ChatEndpoint(
        providerId = "mock",
        displayName = "Sample data",
        baseUrl = "https://mock.invalid/",
        wireFormat = WireFormat.OpenResponses,
        auth = ChatAuth.None,
        model = "mock-standard",
    )

    /**
     * Builds [scenario] on [scope], which must run on the main thread one coroutine at a time.
     * The caller owns [scope] until this returns, then the returned build does.
     */
    suspend fun make(
        context: Context,
        scenario: HarnessScenario,
        live: LiveConnection?,
        permissions: RuntimePermissionRequester,
        scope: CoroutineScope,
        onOpenSettings: () -> Unit,
    ): HarnessBuild {
        val mock = scenario.mockScenario
        val registry = CapabilityViewRegistry()
        val capabilities = mutableListOf<ChatCapability>()
        capabilities += registry.registerMath()
        capabilities += registry.registerCharts()
        capabilities += registry.registerMaps()
        capabilities += registry.registerStandardCards()
        capabilities += registry.registerArtifacts()
        capabilities += registry.registerReminders()
        capabilities += registry.registerCalendar(context, permissions)
        capabilities += registry.registerLocation(context, permissions)
        capabilities += registry.registerHealth(null)
        registry.registerMcpApps()

        val voice = VoiceController.create(context, live?.audio ?: AudioConfiguration.onDevice(context, permissions), permissions)
        registry.registerVoice(voice)

        val isLive = live != null && scenario == HarnessScenario.Live
        val endpoint = if (isLive) live.endpoint else mockEndpoint
        val models = if (isLive) {
            listOf(ModelDescriptor(endpoint.model, endpoint.model, endpoint.displayName, supportsReasoning = true, supportsImages = true))
        } else {
            mockModels
        }

        val showsSamplePhotos = mock == MockScenario.PhotosDrawer || mock == MockScenario.CameraDrawer
        val previewPhotos: List<PreviewPhotoSample> = if (showsSamplePhotos) withContext(Dispatchers.Default) { SamplePhotos.make() } else emptyList()
        val configuration = OpenChatConfiguration(
            endpoint = endpoint,
            transport = if (isLive) null else MockTransport(mock, eventDelay = 18.milliseconds),
            brand = brand,
            capabilities = capabilities,
            registry = registry,
            store = InMemoryConversationStore(mock.seedConversations, mock.seedProjects),
            models = models,
            connectors = connectors,
            previewPhotos = previewPhotos,
            baseInstructions = "You are OpenChat, a helpful assistant in a demo app.",
            onOpenSettings = onOpenSettings,
        )

        val workspace = configuration.makeWorkspace(scope)
        workspace.load()
        val selected = mock.selectedConversationId
        if (selected != null && !mock.isIncognito) workspace.perform(ChatWorkspaceCommand.SelectSession(selected))

        var incognitoSession: ChatSession? = null
        val seed = mock.seedConversations.firstOrNull()
        if (mock.isIncognito && seed != null) {
            // Saved history never includes Incognito chats, so the seed gets its own session.
            workspace.perform(ChatWorkspaceCommand.EnterIncognito)
            incognitoSession = configuration.makeSession(scope, seed)
        }

        // Two photos already in the draft and a third selected in the grid, so the attachment
        // chips, the numbered badge, and the Attach button all show on launch.
        val isPhotosDrawer = mock == MockScenario.PhotosDrawer && previewPhotos.size >= 3
        val draftAttachments = if (isPhotosDrawer) previewPhotos.take(2).map { it.attachment } else mock.draftAttachments
        val selectedPhotoIds = if (isPhotosDrawer) listOf(previewPhotos[2].id) else emptyList()

        return HarnessBuild(scenario, configuration, workspace, voice, incognitoSession, draftAttachments, selectedPhotoIds, scope)
    }

    /** The drawer a scenario opens on launch. */
    fun initialDrawer(scenario: HarnessScenario): ComposerDrawer? = scenario.mockScenario.openDrawer?.let(ComposerDrawer::from)
}
