# UI Parity Checklist

Screen-by-screen visual and interaction contract for `OpenChatUI` (iOS 26+ Liquid Glass, dark-first).

`Built` means the surface is implemented in `ios/Sources/OpenChatUI` but has not yet been verified in `ios/Apps/HarnessApp` on iOS Simulator. Mark it `Verified` after a Simulator pass.

| Surface | Requirement | Copy / Visual Notes | Status |
| :--- | :--- | :--- | :---: |
| **Empty State** | Centered brand mark (`leaf` SF Symbol by default, customizable to any SF Symbol, image asset, or `.none`) + warm serif greeting (`.title2`, `.serif`) | Time-of-day default (`"Good morning."`, `"Good afternoon."`, `"Good evening."`), customizable | Verified |
| **Top Bar (Empty)** | Left circular glass Menu (two uneven horizontal bars), right circular glass Incognito (ghost) | Grouped in `GlassEffectContainer` | Verified |
| **Top Bar (Incognito)** | Left Menu circle, centered `"Incognito"`, right circular glass `×` | Inline muted privacy notice below first reply; bottom tab bar stays visible after the first turn | Verified |
| **Top Bar (Active)** | Left Menu circle, right merged glass capsule (`New chat` or `Activity` when artifacts exist + `…`) | Soft canvas gradient behind the bar so the thread fades out under the glass; scroll-to-bottom floating glass `↓` circle above composer when scrolled up | Verified |
| **Composer (Idle)** | Floating glass pill (`28pt` radius): `[+]` · `Ask <Brand>` · `[mic]` `[waveform]` | Single clean row | Verified |
| **Composer (Focused / Active)** | Expands into glass card: optional attachment chips with circular `×`, multiline text field, bottom row `[+]` `[Model Effort pill]` `[mic]` `[white ↑ Send / Stop]` | Model name in primary text, effort in secondary text, no separator (`Standard Medium`); smooth `glassEffectTransition` | Verified |
| **Inline Bottom Camera** | Opens directly below composer card (keyboard height, ~320pt, rounded top corners, drag pill, `×` close, `···` flip/flash/fullscreen, concentric bottom shutter) | Captures straight into attachment chip strip above; clean Simulator fallback viewfinder (framing marks and one short caption at the top, no centered text) | Verified |
| **Inline Privacy Photos** | Opens directly below composer card using SwiftUI `PhotosPicker` `.photosPickerStyle(.inline)` — zero full Photo Library permission prompt | Subtle privacy caption (`"Photos aren't shared until you select them."`), multi-select chips + `"Attach N items"` pill (sample-photo grid when `previewPhotos` is set; `initialSelectedSampleIDs` pre-selects grid items for demos) | Verified |
| **`+` Popover Menu** | Glass popover: `Camera`, `Photos`, `Files`, `Project`, divider, `Connectors`, `Skills`, `More` | Exact 7 items | Verified |
| **Model & Effort Sheet** | Glass `×`, `"Model"` header, model list with short descriptions + checkmark, bottom `"Effort"` selector (`Low`, `Medium`, `High`) | Clean grouped card | Verified |
| **More Sheet** | Glass `×`, `"More"` header: `Research` toggle, `Memory` toggle, `Permission` (`Auto` / `Ask`), `Devices` | Literal copy | Verified |
| **Message Thread** | Right-aligned slate-blue user bubble (`#212936`, `22pt` radius); full-width editorial assistant text; action bar (`Copy`, `Read Aloud ▶`, `Regenerate`, `Thumbs Up/Down`) | Native text selection; a chat opens at its end; sending closes the keyboard and moves the new message to the top under the top bar, with empty space below so the reply streams in while the screen stays still; `↓` appears only when content sits more than 120pt below the visible area | Verified |
| **Reasoning & Tool Steps** | Collapsible `"Summary"` accordion (bullets + `"Thinking..."` while streaming; hides empty completed reasoning); collapsible tool groups (`"4 steps >"`) | Clean muted disclosure rows | Verified |
| **Tool Approval & Declined** | Inline card: icon badge, `"<Brand> wants to <action>"`, full-width dark target pill (`12pt` radius) showing the call's `title`, `name`, `recipient`, or `query` argument, else the humanized tool name, `"Show details"`, `[Decline]` `[Always allow]` `[Allow once]` (white pill); Declined state: `"Didn't run"` / `"This request was declined"` | Suspends tool loop cleanly | Verified |
| **Session `…` Menu** | `New session`, `Pin`, `Find in session`, `Conversation outline`, `Share`, `Rename`, `Add to project` / `Change project`, `Delete` | Context menu | Verified |
| **Find in Session** | Floating bottom search bar, highlight matches, `N of M` prev/next cycling | Native keyboard search | Verified |
| **Conversation Outline** | Searchable sheet listing turns (`You` / `<Brand>` snippets); tap jumps to turn | Clean jump navigation | Verified |
| **Activity Sheet** | Lists all Artifacts & Files in session with preview and `"Download N files"` CTA | Triggered from header capsule | Verified |
| **Sidebar (`ChatWorkspaceView`)** | Serif brand title, collapsible `Pinned` (Projects + chats), `Recents` (swipe/context actions), bottom docked `[Settings]` `[Search pill]` `[white New Chat circle]` | Opt-in shell feature | Verified |
| **Projects (`ChatWorkspaceView`)** | Pinned & All projects, Archived filter, `+ New project`, Project detail (`Instructions`, `Files`, `Memory`, scoped `Recents`) | Opt-in shell feature | Verified |
| **Bottom Tab Bar** | Optional 3 icons directly on the canvas (Chats, Projects, Artifacts); only the selected tab sits in a `56×38pt` capsule (`elevatedSurface`) | Opt-in shell feature; also shown in Incognito | Verified |
