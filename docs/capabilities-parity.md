# Capabilities Parity Matrix

Every capability is opt-in via its SwiftPM product and conforms to `ChatCapability` (or `InlineBlockParser` for Tier 1 text).

`Built` means the module is implemented but hasn't had a Simulator pass in `ios/Apps/HarnessApp` yet. Mark it `Verified` after one. Each module registers with one call on `CapabilityViewRegistry` (`registerMath()`, `registerCharts()`, `registerMaps()`, `registerStandardCards()`, `registerArtifacts()`, `registerReminders()`, `registerCalendar()`, `registerLocation()`, `registerHealth()`, `registerMCPApps()`), which returns the capabilities to pass to `OpenChatConfiguration`.

| Tier | Capability | Module | Interactive Features | Status |
| :--- | :--- | :--- | :--- | :---: |
| **Tier 1** | Markdown | `OpenChatUI` | Headings, lists, aligned horizontal-scroll tables, checkboxes, blockquotes, links | Verified |
| **Tier 1** | Code Blocks | `OpenChatUI` | Language badge, syntax highlighting, horizontal scroll, one-tap Copy | Verified |
| **Tier 1** | LaTeX Math | `OpenChatMath` | Inline (`$...$`) and display (`$$...$$`) math rendering; upright function names (`\log`, `\ln`, `\sin`, `\cos`, `\tan`, `\lim`, `\max`, `\min`) with TeX thin spacing (`O(n log n)`) | Verified |
| **Tier 2** | Charts | `OpenChatCharts` | Bar, line, scatter Swift Charts with touch tooltips & legend | Verified |
| **Tier 2** | Maps | `OpenChatMaps` | Native MapKit preview with pins, place count, open in Maps (iOS 26 `MKMapItem.location` / `address` APIs) | Verified |
| **Tier 2** | Place Lists | `OpenChatMaps` | Curated photo/description list cards with native `MKLocalSearch` | Verified |
| **Tier 2** | Images | `OpenChatCards` | Horizontal image carousel + zoomable full-screen lightbox | Verified |
| **Tier 2** | Weather | `OpenChatCards` (+ `OpenChatWeatherKit`) | Current conditions + hourly forecast card, pluggable `WeatherDataProvider` | Verified |
| **Tier 2** | Recipes | `OpenChatCards` | Preview card -> `"Start cooking"` sheet with live servings stepper, US/Metric conversion, rescaled ingredients, step timers | Verified |
| **Tier 2** | Quizzes & Flashcards | `OpenChatCards` | Segmented Quiz/Flashcards toggle, hint reveal, instant grading, score summary, flip cards | Verified |
| **Tier 2** | Step Cards | `OpenChatCards` | Numbered walkthrough carousel with `Back / Next`, dots, `"View all steps"` sheet | Verified |
| **Tier 2** | Link Previews | `OpenChatCards` | Rich web source card (title, snippet, domain) opening `SFSafariViewController` | Verified |
| **Tier 2** | Message Drafts | `OpenChatCards` | Email/SMS card (`Approach`, `Subject`, `Body`) with Copy + native Mail/Messages compose sheet | Verified |
| **Tier 2** | Translations | `OpenChatCards` | Source + translated card with Copy & Read Aloud | Verified |
| **Tier 2** | Sports | `OpenChatCards` | Scoreboard, schedule, and standings card (pluggable `SportsDataProvider`) | Verified |
| **Tier 2** | Product Cards | `OpenChatCards` | Single pick, side-by-side comparison, carousel | Verified |
| **Tier 2** | Reminders | `OpenChatReminders` | EventKit connector with approval card & per-action permission | Verified |
| **Tier 2** | Calendar | `OpenChatCalendar` | EventKit connector with read/write approval card (ranges of 24 hours or less read as their start day) | Verified |
| **Tier 2** | Location | `OpenChatLocation` | CoreLocation connector with approval policy | Verified |
| **Tier 2** | Health | `OpenChatHealth` | HealthKit connector isolated in its own product | Verified |
| **Tier 3** | Interactive Widgets | `OpenChatArtifacts` | Inline sandboxed `WKWebView` mini-apps with auto-height & JS↔Swift `sendFollowUp` bridge; CSP meta tag injected first (head tags with `<` or `>` in attribute values get a new head at the start) | Verified |
| **Tier 3** | Artifacts | `OpenChatArtifacts` | Card preview -> full-screen sandboxed `WKWebView` viewer with Share & Edit Details | Verified |
| **Tier 3** | Files | `OpenChatArtifacts` | Generated file card (`.csv`, `.pdf`, `.xlsx`) with QuickLook preview & Share | Verified |
| **Connectors** | Remote MCP & MCP Apps | `OpenChatMCP` | Custom HTTPS MCP server registration, per-tool `Always / Ask / Never`, sandboxed MCP Apps UI | Verified |
| **Voice** | Speech-to-Text (STT) | `OpenChatVoice` | Apple on-device `SpeechAnalyzer`, ElevenLabs Scribe, Groq Whisper, OpenAI, Deepgram, custom | Planned |
| **Voice** | Text-to-Speech (TTS) | `OpenChatVoice` | Apple `AVSpeechSynthesizer`, ElevenLabs, Groq Orpheus, OpenAI, Cartesia, custom (mix & match with STT) | Planned |
