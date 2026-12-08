# OpenChatUI Architecture

`OpenChatUI` is a modular, MIT-licensed Swift 6.2 / iOS 26+ chat framework designed around strict layer boundaries, headless command-driven state, standards-first API transports, and opt-in capabilities.

## Layer Graph

| Layer | Modules | Allowed Dependencies | Forbidden Imports |
| :--- | :--- | :--- | :--- |
| **L0** | `OpenChatModels` | `Foundation`, `OSLog` | Any UI, networking, or Apple privacy framework |
| **L1** | `OpenChatTransports`, `OpenChatCore` | L0, `Foundation`, `OSLog` | `SwiftUI`, `UIKit`, `WebKit`, `MapKit`, `EventKit`, `HealthKit`, `Charts`, `PhotosUI`, `AVFoundation`, `Speech` |
| **L2** | `OpenChatProviders`, `OpenChatWeatherKit` | L0, L1 (+ `WeatherKit` in `OpenChatWeatherKit` only) | `SwiftUI`, `UIKit` |
| **L3** | `OpenChatUI` | L0, L1, `SwiftUI`, `PhotosUI`, `UniformTypeIdentifiers`, `AVFoundation` (inline camera preview) | `HealthKit`, `EventKit`, `CoreLocation`, `MapKit`, `WebKit`, `WeatherKit` |
| **L4** | `OpenChatMath`, `OpenChatCharts`, `OpenChatMaps`, `OpenChatCards`, `OpenChatArtifacts`, `OpenChatVoice`, `OpenChatReminders`, `OpenChatCalendar`, `OpenChatLocation`, `OpenChatHealth`, `OpenChatMCP` | L0, L1, L3 + their own domain Apple framework | Cross-imports between L4 modules |
| **L5** | `Apps/HarnessApp`, `Tools/OpenChatCheck` | Any library product | Never shipped as library products |

Enforced mechanically by `swift run --package-path Tools/OpenChatCheck openchat-check layers`.

## Transport Architecture

- **Canonical Internal Model:** Typed `ChatItem`s (`message`, `reasoning`, `toolCall`, `toolResult`, `artifact`) and `ChatStreamEvent`s modeled after the Linux Foundation AAIF **Open Responses** specification.
- **Default Wire Format:** `OpenResponsesTransport` (`POST /v1/responses`), defaulting to stateless client-managed history so switching providers never breaks.
- **Universal Fallback:** `ChatCompletionsTransport` (`POST /v1/chat/completions`) with resilient parsing for `delta.reasoning_content`, `delta.reasoning`, and inline `<think>...</think>` blocks.
- **Optional Auto-Fallback (`WireFormat.auto`):** Tries `POST /responses` once and caches fallback to `POST /chat/completions` only on explicit HTTP `404` or `405`.
- **Dual Auth (`AuthProvider`):** Supports direct keys (`.apiKey`, `.keychain`), dynamic async bearer tokens (`.bearerToken`), full custom proxy request signers (`.custom`), and `.none` for local servers.

## Decoupled Voice Architecture (`OpenChatVoice`)

Speech-to-Text (`SpeechToTextProvider`) and Text-to-Speech (`TextToSpeechProvider`) are completely independent protocols sharing the same `AuthProvider`:
- Mix and match freely (for example: ElevenLabs Scribe for dictation + Groq Orpheus for Read Aloud, or Apple on-device `SpeechAnalyzer` + ElevenLabs TTS).
- Optional `LiveVoiceSessionProvider` hook for realtime voice mode.

## Capability System (`ChatCapability`)

Each capability registers:
- Optional JSON Schema `tools` injected into requests **only when enabled**
- `defaultApprovalPolicy` (`alwaysAllow`, `ask`, `never`)
- `execute(toolName:argumentsJSON:context:)`
- `@MainActor func makeView(for:context:)` receiving a `CapabilityViewContext` (follow-up prompts, sheet presentation, artifact viewer, copy/share, card state persistence)

### Card Payloads and Shared Card Chrome

- Card payloads are L0 `Codable` types. `PayloadCoding` encodes them into `ArtifactItem.payload` and decodes model arguments, accepting ISO 8601 dates.
- `CapabilityResult.card(...)`, `.json(...)`, `.failure(...)` and `ToolArguments` (L1) keep capability `execute` code short and failures plain.
- Because L4 modules can't import each other, the card surface lives in L3: `CapabilityCard`, `CapabilityCardHeader`, `CapabilityPillButton`, `CapabilityRemoteImage`, `CapabilityUnavailableCard`, and `CapabilityViewRegistry.registerCard(capabilityID:payload:view:)`, which shows a plain "can't be shown" card when a payload fails to decode.
- Apple connectors (`OpenChatReminders`, `OpenChatCalendar`, `OpenChatLocation`, `OpenChatHealth`) default to `.ask`, parse calls into pure request types for approval copy, and return plain-language failures when access is off or unavailable.

## WebView Sandbox Security (`OpenChatArtifacts` & `OpenChatMCP`)

- `WKWebsiteDataStore.nonPersistent()` for full session isolation
- Strict default CSP (`default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:;`)
- Top-level navigations blocked; external links open externally only on explicit user gesture
- Narrow allowlisted JS bridge (`window.openChatUI.resize`, `sendFollowUp`, `copy`)
