# open-chat-ui

MIT-licensed native AI chat UI framework: SwiftUI for iOS 26+ (`ios/`, with `Package.swift` at the root so SwiftPM git URLs resolve) and Jetpack Compose for Android API 26+ (`android/`). Both platforms share the same module layout and harness scenarios.

## Commands

- `swift run --package-path ios/Tools/OpenChatCheck openchat-check ci`: layer, docs and hygiene checks (CI runs this)
- `swift test`
- `cd android && ./gradlew test assembleDebug`
- Visual checks: launch `ios/Apps/HarnessApp` or `android/harness-app` with a `--scenario` (see `docs/harness.md`). Don't add XCUITest or other screen-rendering test suites.

## Rules

- Clean-room implementation: never copy proprietary source, SVG icons, brand assets or trademarks from third-party apps. Work from the UX described in `docs/`.
- Layer boundaries are enforced by `openchat-check layers` (see `docs/architecture.md`):
  - L0 `OpenChatModels`: Foundation and OSLog only.
  - L1 `OpenChatTransports`, `OpenChatCore`: no UI or privacy-gated frameworks.
  - L2 `OpenChatProviders`, `OpenChatWeatherKit`: depend on L0 and L1 only.
  - L3 `OpenChatUI`: must not link HealthKit, EventKit, CoreLocation, MapKit, WebKit or WeatherKit.
  - L4 opt-in capability modules depend on L0 to L3 and never on each other.
- Views are thin projections over `ChatSession` / `ChatWorkspace` commands. Business logic, tool loops, approval gates and state transitions live in `OpenChatCore`.
- Colors, typography and radii come from `ChatTheme` tokens so host apps can theme everything.
- Liquid Glass (`.glassEffect`, `GlassEffectContainer`) only on floating chrome, the composer and modal controls, never inside scrolling message cells.
- User-facing errors are plain US English. Never show HTTP codes, URLs, JSON or Swift error descriptions; log those to OSLog.
- Unconfigured capabilities must say so rather than silently succeed.
- `openchat-check ci` fails if `AGENTS.md`, `CLAUDE.md` or any `docs/*.md` it lists goes missing.

## Tests

- Pure-logic tests go in `ios/Tests/*Tests/` using Swift Testing. Each must guard a real invariant or failure mode, not pad coverage.
- Bug fixes get a regression test. Parser or crash fixes add the malformed input to the hostile-input sweep in `ios/Tests/OpenChatTransportsTests/`.
- Never delete, weaken or skip existing tests to make a check pass.

## When a change lands

- Update the relevant rows in `docs/gaps.md` and `docs/*-parity.md`.
- For user-visible changes, add a one-line note at `unreleased/<slug>.<type>.md` (types in use: `feature`, `changed`, `fixed`).
