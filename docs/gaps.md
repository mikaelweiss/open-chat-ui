# Ranked Gaps & Roadmap

Tracks remaining work in priority order. When a PR lands an item, update its status and the matching `docs/*-parity.md` file.

| # | Area | Status | Notes |
| :--- | :--- | :--- | :--- |
| 1 | L0–L1 Models, Transports (`OpenResponses`, `ChatCompletions`, `.auto`), Auth, Presets, Core `ChatSession` & `ChatWorkspace` | Done | 17-module package with pure-logic Swift Testing coverage across all transports, auth, session tool/approval loops, and stores |
| 2 | L2 Optional Providers (`AnthropicMessagesTransport`, `GeminiTransport`, `OpenChatWeatherKit`) | Done | Native direct-API adapters and optional WeatherKit provider |
| 3 | L3 `OpenChatUI` (`ChatView`, `ChatWorkspaceView`, Liquid Glass chrome, inline Camera drawer, inline privacy-preserving Photos picker, composer, sheets, search/outline, activity) | Verified | Verified on iOS 27.2 Simulator (`iPhone 18 Pro`) across all scenarios |
| 4 | L4 Tier 1–3 Capabilities (Math, Charts, Maps, Cards, Artifacts/Widgets/Files, Voice STT/TTS, Apple Connectors, MCP) | Verified | Verified with pure-logic tests (368 tests across 44 suites) and live Simulator inspection |
| 5 | L5 `ios/Apps/HarnessApp` + `ios/Tools/OpenChatCheck` + README screenshots | Verified | XcodeGen demo/harness project builds cleanly for iOS Simulator with all 10 scenarios and README screenshots |
| 6 | `SQLiteConversationStore` (WAL, migrations, FTS5 search) and background runs (`ResumableChatTransport`, detach vs. stop, foreground resume, remote approvals, push deep links) | Implemented | Pure-logic tests for the store, transport wire format, and session/workspace lifecycle; Simulator verification of scene-phase handling pending |
| 7 | Live MCP Apps streaming resource updates & OAuth PKCE token refresh | Planned | Post-v1 hardening for third-party remote MCP servers |
| 8 | A2UI 1.0 declarative SwiftUI renderer adapter (`OpenChatProviders`) | Planned | Optional generative UI catalog plugin |
| 9 | Android L0–L2 (`:openchat-models`, `:openchat-transports`, `:openchat-core`, `:openchat-providers`) unit tests | Done | JUnit 5 ports of the iOS transport suites: SSE parsing and hostile input, auth, endpoint presets, Open Responses (background runs, resume and cancel, run-ID path escaping, sequence numbers, server-side tools), Chat Completions, Auto fallback, Anthropic, Gemini, and mock scenarios |
| 10 | Android L3 `:openchat-ui` (Jetpack Compose + Material 3: `ChatView`, `ChatWorkspaceView`, composer, inline CameraX and Photo Picker drawers, sheets, theme tokens, `CapabilityViewRegistry`) | Verified | Verified on Android API 36 emulator (`Pixel 8`) across all scenarios with 0 warnings and pure-logic tests |
| 11 | Android L4 capability modules + L5 `android/harness-app` (`dev.openchatui.harness`) + README screenshots | Verified | 757/757 Android unit tests passing across all 17 modules, `harness-app` verified on Android API 36 emulator with all 9 README screenshots captured in `docs/images/android/` |
