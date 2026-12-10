# HarnessApp Verification Guide

`ios/Apps/HarnessApp` is a thin iOS 26 Simulator app containing zero business logic. It wires `OpenChatUI` + all opt-in capability products to deterministic `MockTransport` scenarios (plus an optional live-endpoint switcher) so contributors and AI agents can launch straight to any screen in seconds without API keys.

## Launch Arguments

Pass `--scenario <name>` when launching the Simulator app (`simctl launch ... --scenario <name>` or via Xcode scheme arguments):

| Scenario | What It Displays |
| :--- | :--- |
| `empty` | Empty `ChatWorkspaceView` state: `leaf` brand mark, serif greeting, top glass Menu & Incognito buttons, floating glass composer, bottom 4-tab bar |
| `incognito` | Incognito mode with `"Incognito"` header, `×` close button, first turn starting at the top, action bar (`Copy`, `Read Aloud`, `Regenerate`), inline privacy notice, and bottom 4-tab bar |
| `active-thread` | Multi-turn conversation with collapsible Reasoning summary, Markdown table, syntax-highlighted Swift code block, LaTeX math, and action bar |
| `camera-drawer` | Focused composer card with the inline bottom Camera drawer open (drag pill, `×`, `···`, bottom shutter button) |
| `photos-drawer` | Focused composer card with two attached sample photo chips (`×` badges) and the inline Photos drawer open, one sample photo pre-selected (blue `1` badge, `"Attach 1 item"` pill) |
| `all-cards` | Full capability showcase, opening at the top: Charts, Map, Recipe card (`Start cooking`), Weather, Place List, Images carousel, Quiz & Flashcards, Step Cards, Link Previews, Message Draft, Translation, Sports, Product Card |
| `tool-approval` | Pending inline tool approval card (`Decline`, `Always allow`, `Allow once`, expandable `Show details`) alongside a declined execution row |
| `artifacts-and-files` | Inline sandboxed Interactive Widget (task streak calculator with sliders & follow-up button), Artifact preview card, File card (`.csv`), and Activity sheet trigger |
| `workspace-shell` | Sidebar drawer open showing Pinned projects/chats, Recents, Search bar, and New Chat button |
| `live` | Live endpoint configurator for OpenRouter, Baseten, Fireworks, DeepInfra, OpenAI, or custom proxy + independent STT/TTS provider pickers |

Add `--send "<text>"` (repeatable) to send messages after launch, one turn at a time. A scenario's first send gets its scripted reply; later sends get a long multi-paragraph reply that streams past the bottom of the screen.

Add `--sheet <name>` to open a chat sheet on launch: `model`, `more`, `connectors`, `skills`, `project-picker`, `outline`, `activity`, or `summary` (the first activity row's Summary).

Add `--artifact <id>` to open an artifact full screen on launch, for example `art_guide` (Markdown) or `art_tracker` (HTML) in `artifacts-and-files`.

Add `--open-chat "<title>"` to open a seeded chat by title, `--tab projects` or `--tab artifacts` to open on that tab, and `--sidebar-closed` to keep `workspace-shell`'s sidebar closed.

## Switching Scenarios Without Relaunching

Open the sidebar and tap Settings. The Settings sheet lists every scenario; tap one to rebuild the app in that state. The `Live endpoint and audio` row opens the same sheet as `--scenario live`.

## Live Mode

The live sheet connects to OpenRouter, Baseten, Fireworks, DeepInfra, OpenAI, or a custom proxy (Open Responses, Chat Completions, or Auto). Dictation (Apple, ElevenLabs, Groq, OpenAI, Deepgram) and Read Aloud (Apple, ElevenLabs, Groq, OpenAI, Cartesia) are chosen independently, each with its own key. Keys stay in memory for the current launch only. `Use sample data` returns to the mock scenarios.

## Building & Running on Simulator

```bash
cd ios/Apps/HarnessApp
xcodegen generate
xcodebuild -project HarnessApp.xcodeproj -scheme HarnessApp \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
```

## Android Harness

`android/harness-app` (`dev.openchatui.harness`) is the Android counterpart: same scenarios, same Settings and Live sheets, every L4 module wired into `CapabilityViewRegistry`, and procedurally drawn sample photos for the camera and Photos drawers. It is a `singleTop` activity, so a second `am start` switches scenarios in place.

```bash
cd android
ANDROID_HOME=/opt/android-sdk ./gradlew :harness-app:assembleDebug
adb install -r harness-app/build/outputs/apk/debug/harness-app-debug.apk
adb shell am start -n dev.openchatui.harness/.MainActivity --es scenario all-cards --es appearance dark
```

`scenario` takes the names in the table above; a missing or unknown name opens `empty`. `appearance` is `light` or `dark`; leave it out to follow the system setting. On Android, Dictation and Read Aloud offer `Android` in place of `Apple`. Reminders and Health have no Android data provider yet, so their connectors say they aren't set up.
