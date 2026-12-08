# OpenChatUI

A modular, MIT-licensed SwiftUI chat framework for **iOS 26+**. Drop a complete Liquid Glass AI chat interface into any iOS app, connect it to any **Open Responses** or **OpenAI Chat Completions** endpoint, and opt into only the in-chat capabilities your app needs.

## Screenshots

| Empty state | Inline camera | Privacy-preserving photos |
| :---: | :---: | :---: |
| ![Empty state](docs/images/empty-state.png) | ![Inline camera drawer](docs/images/inline-camera.png) | ![Inline privacy-preserving photos drawer](docs/images/inline-photos.png) |

| Native cards | Widgets & artifacts | Tool approval |
| :---: | :---: | :---: |
| ![Native in-chat cards](docs/images/cards.png) | ![Sandboxed widgets, artifacts, and files](docs/images/artifacts-and-widgets.png) | ![Inline tool approval card](docs/images/tool-approval.png) |

| Incognito | Workspace sidebar | Live endpoint & audio |
| :---: | :---: | :---: |
| ![Incognito session](docs/images/incognito.png) | ![Workspace sidebar](docs/images/sidebar.png) | ![Live endpoint and independent dictation/Read Aloud settings](docs/images/live-settings.png) |

## Features

- **Native iOS 26 Liquid Glass UI:** Dark-first editorial typography, floating glass navigation and composer chrome, collapsible reasoning summaries, grouped tool steps, inline tool approvals, Find in session, Conversation outline, and Activity sheet.
- **Two-layer SwiftUI composition:** Embed `ChatView` inside any tab, sheet, or `NavigationStack`, or launch `ChatWorkspaceView` for the full shell (Sidebar, Pinned/Recents, Search, Projects, Incognito, and optional bottom tab bar).
- **Inline Camera & Privacy-Preserving Photos:** Camera opens directly below the composer card rather than full-screen; Photos embeds SwiftUI's out-of-process `.photosPickerStyle(.inline)` so the app never requests full Photo Library access.
- **Standards-first transports:** Built on an internal Open Responses item/event model with zero-dependency **`OpenResponsesTransport`** (`POST /v1/responses`, default) and **`ChatCompletionsTransport`** (`POST /v1/chat/completions`, universal fallback, plus opt-in `WireFormat.auto` fallback on HTTP `404`/`405`).
- **One-line provider presets + dual auth:** Built-in presets for OpenRouter, Baseten (Model APIs & Dedicated), Fireworks, DeepInfra, Together, Groq, Cerebras, OpenAI, xAI, DeepSeek, Mistral, Gemini, Ollama, LM Studio, and custom backend proxies. Supports both direct API keys / Keychain and dynamic async bearer tokens or custom request signers (`AuthProvider`).
- **Decoupled Speech-to-Text & Read Aloud (`OpenChatVoice`):** Mix and match transcription and Read Aloud providers independently—for example, ElevenLabs Scribe for dictation and Groq Orpheus for Read Aloud, or Apple's on-device `SpeechAnalyzer` and `AVSpeechSynthesizer`.
- **Pluggable 3-tier capabilities:** Leave out modules you don't want (zero unused Apple framework linkage or App Store privacy prompts) or add your own custom cards with one `ChatCapability` conformance.
- **Zero third-party dependencies.**

## Quick Start

Add the package in Xcode or `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/mikaelweiss/open-chat-ui.git", from: "0.1.0")
]
```

Connect an endpoint, register the capabilities you want, and render `ChatView` or `ChatWorkspaceView`:

```swift
import SwiftUI
import OpenChatUI
import OpenChatCharts
import OpenChatMaps
import OpenChatCards
import OpenChatArtifacts
import OpenChatVoice

struct AssistantScreen: View {
    private let configuration: OpenChatConfiguration
    @State private var workspace: ChatWorkspace

    init() {
        let registry = CapabilityViewRegistry()
        var capabilities: [any ChatCapability] = []
        capabilities += registry.registerCharts()
        capabilities += registry.registerMaps()
        capabilities += registry.registerStandardCards()
        capabilities += registry.registerArtifacts()

        // Mix and match any transcription and Read Aloud providers independently:
        let voice = VoiceController(configuration: AudioConfiguration(
            transcription: ElevenLabsSpeechToTextProvider(auth: .apiKey(elevenLabsKey)),
            readAloud: GroqTextToSpeechProvider(auth: .apiKey(groqKey))
        ))
        registry.registerVoiceHandlers(voice)

        let config = OpenChatConfiguration(
            endpoint: .openRouter(
                auth: .bearerToken { try await AppAuth.shared.accessToken() },
                model: "anthropic/claude-opus-4.5"
            ),
            brand: OpenChatBrandConfig(
                appName: "MyApp",
                assistantName: "Assistant",
                brandMarkImageName: "leaf" // SF Symbol, "asset:MyLogo", or "" for greeting only
            ),
            capabilities: capabilities,
            registry: registry
        )
        self.configuration = config
        self._workspace = State(initialValue: config.makeWorkspace())
    }

    var body: some View {
        ChatWorkspaceView(workspace: workspace, configuration: configuration, options: .full)
    }
}
```

### Theming

By default (`theme: nil`), `OpenChatUI` follows the system Light/Dark appearance using `brand.lightTheme` and `brand.darkTheme`. Customize either palette on `OpenChatBrandConfig`, or pass an explicit `theme` to `OpenChatConfiguration` to pin a single appearance:

```swift
var dark = ChatTheme.defaultDark
dark.colors.accent = .hex("#3B82F6")

var light = ChatTheme.defaultLight
light.colors.accent = .hex("#2563EB")

let config = OpenChatConfiguration(
    endpoint: endpoint,
    brand: OpenChatBrandConfig(
        appName: "MyApp",
        darkTheme: dark,
        lightTheme: light
    )
    // Pass `theme: dark` to pin dark mode regardless of system appearance.
)
```

### Saving Chats and Background Runs

**Bring your own key.** Keep history on the device with the built-in SQLite store. Chats are saved in one file in Application Support, search ignores case and accents, and Incognito chats are never written:

```swift
let config = OpenChatConfiguration(
    endpoint: .openAI(auth: .keychain(service: "com.myapp", account: "openai"), model: "gpt-5"),
    store: try SQLiteConversationStore(url: SQLiteConversationStore.defaultURL())
)
```

Use `SQLiteConversationStore.inMemory()` for previews and tests.

**Your own account server.** Turn on `backgroundRuns` so a response keeps running on your server when people leave the app:

```swift
let config = OpenChatConfiguration(
    endpoint: .proxy(
        baseURL: URL(string: "https://api.myapp.com/v1")!,
        auth: .bearerToken { try await AppAuth.shared.accessToken() },
        model: "assistant",
        backgroundRuns: true
    ),
    store: try SQLiteConversationStore(url: SQLiteConversationStore.defaultURL())
)
```

With `backgroundRuns: true`:

- Each request sends `"background": true` and `"store": true`. The run ID is saved with the chat as soon as the response starts, so even a force-quit right after sending can pick it back up.
- When the app moves to the background, `ChatWorkspaceView` and `ChatView` stop listening without stopping the run. When the app comes back, they re-attach and continue from the last event they received, so nothing is repeated.
- Stop cancels the run on the server.
- Your server needs `POST /responses` with `background: true`, `GET /responses/{id}?stream=true&starting_after={n}`, and `POST /responses/{id}/cancel`.
- Tool calls your server asks people to approve are forwarded with `ResumableChatTransport.resolveApproval(runID:callID:decision:)`. The built-in transports don't implement it, so supply your own `ResumableChatTransport` if your server uses server-side approvals.

To open a finished chat when someone taps a push notification, pass its ID to the workspace. It leaves Incognito, selects the chat, marks it read, and re-attaches if the run is still going:

```swift
func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    let info = response.notification.request.content.userInfo
    guard let id = (info["conversation_id"] as? String).flatMap(UUID.init(uuidString:)) else { return }
    await workspace.openConversation(id: id)
}
```

If you build your own shell instead of `ChatWorkspaceView`, call `workspace.refresh()` when the app becomes active and `workspace.detachActiveSession()` when it moves to the background.

### Adding Your Own Capability

Conform to `ChatCapability` (in `OpenChatCore`) and register a SwiftUI renderer in `CapabilityViewRegistry`. Its JSON Schema tool definition is injected into model requests automatically—only when the capability is enabled.

```swift
struct InvoiceCardCapability: ChatCapability {
    let id = "com.myapp.invoice"
    let displayName = "Invoice"
    let systemImage = "doc.text"
    let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    var tools: [ChatToolDefinition] {
        [ChatToolDefinition(
            name: "render_invoice",
            description: "Display an invoice summary card.",
            parameters: invoiceSchema
        )]
    }

    func execute(toolName: String, argumentsJSON: String, context: CapabilityExecutionContext) async throws -> CapabilityExecutionResult {
        let data = Data(argumentsJSON.utf8)
        _ = try JSONDecoder().decode(InvoicePayload.self, from: data)
        return .rendered(modelOutput: #"{"status":"displayed"}"#, renderPayload: data)
    }
}
```

## Modular Products

Import only what your app uses—privacy-gated Apple frameworks stay isolated in their own products:

| Product | Layer | Contents |
| :--- | :---: | :--- |
| `OpenChatModels` | L0 | Canonical items, stream events, capability payloads, theme tokens, `ChatError` |
| `OpenChatTransports` | L1 | `OpenResponsesTransport`, `ChatCompletionsTransport`, `AutoTransport`, `AuthProvider`, 16 presets |
| `OpenChatCore` | L1 | Command-driven `ChatSession` & `ChatWorkspace`, tool/approval loop, background-run resume, Markdown AST, `ConversationStore` + `SQLiteConversationStore` |
| `OpenChatProviders` | L2 | Direct native `AnthropicMessagesTransport` (`/v1/messages`) & `GeminiTransport` |
| `OpenChatWeatherKit` | L2 | Optional Apple `WeatherKit` adapter |
| `OpenChatUI` | L3 | `ChatView`, `ChatWorkspaceView`, Liquid Glass chrome, inline Camera & Photos drawers, Markdown & Code |
| `OpenChatMath` | L4 | Native SwiftUI inline & display LaTeX renderer |
| `OpenChatCharts` | L4 | Native Swift Charts cards (bar, line, scatter with interactive tooltips) |
| `OpenChatMaps` | L4 | Native MapKit pin previews & `MKLocalSearch` place lists |
| `OpenChatCards` | L4 | Images, Weather, Recipes (servings stepper, US/Metric scaling, timers), Quizzes/Flashcards, Step Cards, Link Previews, Message Drafts, Translations, Sports, Products |
| `OpenChatArtifacts` | L4 | Sandboxed `WKWebView` inline Widgets (with JS↔Swift follow-up bridge), Artifacts, and File cards |
| `OpenChatVoice` | L4 | Independent STT (Apple, ElevenLabs, Groq, OpenAI, Deepgram) & TTS (Apple, ElevenLabs, Groq, OpenAI, Cartesia) |
| `OpenChatReminders` | L4 | Native EventKit Reminders connector |
| `OpenChatCalendar` | L4 | Native EventKit Calendar connector |
| `OpenChatLocation` | L4 | Native CoreLocation connector |
| `OpenChatHealth` | L4 | Native HealthKit connector |
| `OpenChatMCP` | L4 | Pure-Swift Streamable HTTP MCP client, per-tool permissions, and sandboxed MCP Apps |

## Demo & Harness App

`Apps/HarnessApp` is an XcodeGen iOS 26 project wired to deterministic offline scenarios plus a live endpoint & audio settings sheet (OpenRouter, Baseten, Fireworks, DeepInfra, OpenAI, Custom Proxy + independent Dictation and Read Aloud providers):

```bash
cd Apps/HarnessApp
xcodegen generate
open HarnessApp.xcodeproj
```

Pass `--scenario <name>` (`empty`, `incognito`, `active-thread`, `camera-drawer`, `photos-drawer`, `all-cards`, `tool-approval`, `artifacts-and-files`, `workspace-shell`, `live`) or switch scenarios from Settings inside the sidebar. See [docs/harness.md](docs/harness.md).

## Contributing & Verification

This repository is structured for both human contributors and AI coding agents. Read [AGENTS.md](AGENTS.md) before opening a pull request.

```bash
swift run --package-path Tools/OpenChatCheck openchat-check ci
swift test
```

## Documentation

- [AGENTS.md](AGENTS.md) — Contributor and agent rules, layer boundaries, and PR guidelines
- [docs/architecture.md](docs/architecture.md) — Module graph, transport contracts, and WebView sandbox model
- [docs/transport-parity.md](docs/transport-parity.md) — LLM, STT, and TTS endpoint compatibility matrix
- [docs/capabilities-parity.md](docs/capabilities-parity.md) — All three tiers of in-chat capabilities
- [docs/ui-parity.md](docs/ui-parity.md) — Screen-by-screen UI contract
- [docs/gaps.md](docs/gaps.md) — Ranked roadmap of remaining work

## License

MIT. See [LICENSE](LICENSE).
