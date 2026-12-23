# Clicky - Agent Instructions

<!-- This is the single source of truth for all AI coding agents. CLAUDE.md is a symlink to this file. -->
<!-- AGENTS.md spec: https://github.com/agentsmd/agents.md — supported by Claude Code, Cursor, Copilot, Gemini CLI, and others. -->

## Overview

macOS menu bar companion app. Lives entirely in the macOS status bar (no dock icon, no main window). Clicking the menu bar icon opens a custom floating panel with companion voice controls. Uses push-to-talk (ctrl+option) to capture voice input, transcribes it via AssemblyAI streaming, and sends the transcript + a screenshot of the user's screen to Claude. Claude responds with text (streamed via SSE) and voice (ElevenLabs TTS), one sentence at a time. While each sentence is spoken, Clicky draws what it is talking about on a transparent overlay — rings, highlight boxes, arrows, lines, polygons and text labels — and a blue cursor can fly to and point at UI elements Claude references, on any connected monitor.

All API keys live on a Cloudflare Worker proxy — nothing sensitive ships in the app.

## Architecture

- **App Type**: Menu bar-only (`LSUIElement=true`), no dock icon or main window
- **Framework**: SwiftUI (macOS native) with AppKit bridging for menu bar panel and cursor overlay
- **Pattern**: MVVM with `@StateObject` / `@Published` state management
- **AI Chat**: Claude (Sonnet 4.6 default, Opus 4.6 optional) via Cloudflare Worker proxy with SSE streaming
- **Speech-to-Text**: OpenRouter buffered WAV upload or AssemblyAI real-time streaming (`u3-rt-pro` model) via websocket, with OpenAI and Apple Speech as fallbacks
- **Text-to-Speech**: ElevenLabs (`eleven_flash_v2_5` model), or OpenRouter's speech route when the Worker has `OPENROUTER_API_KEY`, via Cloudflare Worker proxy. An answer is spoken as an ordered queue of segments: speech is requested for up to two segments at a time and played back strictly in order (`OrderedSpeechQueue` decides, `ElevenLabsTTSClient` plays).
- **Screen Capture**: ScreenCaptureKit (macOS 14.2+), multi-monitor support
- **Voice Input**: Push-to-talk via `AVAudioEngine` + pluggable transcription-provider layer. System-wide keyboard shortcut via listen-only CGEvent tap.
- **Explanation Segments**: Claude replies in JSON Lines. Each line is one explanation segment: `{"say": ..., "shapes": [...]}`. Lines are decoded as they stream in (`ExplanationSegment.swift`), each `say` is queued for speech, and a segment's shapes appear at the moment its audio starts playing. The prompt for this protocol lives in `ExplanationProtocolPrompt.swift`.
- **Screen Drawing**: Shapes are `ring`, `highlight`, `underline`, `spotlight`, `badge`, `arrow`, `line`, `polygon` and `label`, each with an optional `tone` (`accent` for the thing to act on, `context` for orientation). A marking shape names a listed screen anchor by `"target":"<id>"`, or gives screenshot pixel coordinates with an optional 1-based `screen`; decoding resolves targets into pixel geometry on the anchor's screen and rejects unknown ids. They are scaled to overlay points, drawn by `ScreenDrawingOverlayView` beneath the cursor on the matching monitor, kept until the answer ends, and cleared 1 second after the last sentence or immediately when the hotkey is pressed.
- **Element Pointing**: A `point` shape maps its coordinates to the correct monitor and animates the blue cursor along a bezier arc to the target. The onboarding demo still uses a trailing `[POINT:x,y:label]` tag with its own prompt.
- **Concurrency**: `@MainActor` isolation, async/await throughout
- **Analytics**: PostHog via `ClickyAnalytics.swift`

### API Proxy (Cloudflare Worker)

The app never calls external APIs directly. All requests go through a Cloudflare Worker (`worker/src/index.ts`) that holds the real API keys as secrets.

| Route | Upstream | Purpose |
|-------|----------|---------|
| `POST /chat` | Anthropic Messages API or OpenRouter | Claude vision + streaming chat |
| `POST /tts` | ElevenLabs or OpenRouter | ElevenLabs TTS audio |
| `POST /transcribe` | OpenRouter | Transcribes a completed WAV recording |
| `POST /transcribe-token` | `streaming.assemblyai.com/v3/token` | Fetches a short-lived (480s) AssemblyAI websocket token |

Worker secrets: `OPENROUTER_API_KEY` for OpenRouter, or `ANTHROPIC_API_KEY`, `ASSEMBLYAI_API_KEY`, and `ELEVENLABS_API_KEY` for direct provider access.
Worker vars: `ELEVENLABS_VOICE_ID`

### Key Architecture Decisions

**Menu Bar Panel Pattern**: The companion panel uses `NSStatusItem` for the menu bar icon and a custom borderless `NSPanel` for the floating control panel. This gives full control over appearance (dark, rounded corners, custom shadow) and avoids the standard macOS menu/popover chrome. The panel is non-activating so it doesn't steal focus. A global event monitor auto-dismisses it on outside clicks.

**Cursor Overlay**: A full-screen transparent `NSPanel` hosts the blue cursor companion. It's non-activating, joins all Spaces, and never steals focus. The cursor position, response text, waveform, and pointing animations all render in this overlay via SwiftUI through `NSHostingView`.

**Global Push-To-Talk Shortcut**: Background push-to-talk uses a listen-only `CGEvent` tap instead of an AppKit global monitor so modifier-based shortcuts like `ctrl + option` are detected more reliably while the app is running in the background.

**Escape Cancels The Interaction**: The same event tap reports Escape presses. Escape discards a recording without sending it, cancels a pending or playing answer, stops the speech and clears the pointing target and shapes. The tap is listen-only, so the frontmost app also receives the key.

**Shared URLSession for AssemblyAI**: A single long-lived `URLSession` is shared across all AssemblyAI streaming sessions (owned by the provider, not the session). Creating and invalidating a URLSession per session corrupts the OS connection pool and causes "Socket is not connected" errors after a few rapid reconnections.

**New AVAudioEngine Per Recording**: Each push-to-talk recording creates its own `AVAudioEngine`. An engine keeps the format of the input device it first saw, and after the default input changes (a headset connects or disconnects) installing a tap with that format raises an Objective-C exception that Swift cannot catch; the exception unwinds a main-actor task and the main queue stops running.

**Capture The Screens At Hotkey Release**: Releasing the hotkey starts capturing the screens and collecting their anchors, so text recognition (a second or more on a busy screen) runs while the speech is being transcribed. A question that arrives without a release captures when it is sent.

**Restart Capture When The Input Device Changes Mid-Recording**: macOS stops a running `AVAudioEngine` when its input device changes format and only posts `AVAudioEngineConfigurationChange`. A Bluetooth headset that has been idle does this at the start of a recording, because opening its microphone moves it from music mode to call mode just after the engine starts. Changing the default input while recording does it too. `BuddyDictationManager` answers the notification by recording on with a new engine; without that the recording stays empty and releasing the hotkey sends nothing.

**Transient Cursor Mode**: When "Show Clicky" is off, pressing the hotkey fades in the cursor overlay for the duration of the interaction (recording → response → TTS → optional pointing and drawing), then fades it out automatically after 1 second of inactivity, once the answer's shapes have been cleared.

**Speak-And-Draw Sync Without Timestamps**: The only signal that ties drawing to speech is "this segment's audio started playing". That works with any speech provider behind the Worker, including the OpenRouter path, which returns plain MP3 with no character timestamps. The cost is one TTS request per sentence and a possible short pause between sentences.

**Strict Reply Decoding**: A reply line that is not a valid explanation segment ends the answer with an error instead of being spoken, because the fallback would read JSON aloud. If nothing has been heard yet the whole answer fails as before; if part was heard, speech and shapes stop and an on-screen message asks the user to try again. The one tolerated case is a reply cut off by `max_tokens`, whose unfinished last line is dropped.

**Conversation History Format**: Assistant turns are stored as say-only JSON Lines (shapes removed) of the segments that actually started playing, including for interrupted and failed answers. Keeping the protocol's format in the history stops old turns from pulling Claude back to plain text.

## Key Files

| File | Lines | Purpose |
|------|-------|---------|
| `leanring_buddyApp.swift` | ~89 | Menu bar app entry point. Uses `@NSApplicationDelegateAdaptor` with `CompanionAppDelegate` which creates `MenuBarPanelManager` and starts `CompanionManager`. No main window — the app lives entirely in the status bar. |
| `CompanionManager.swift` | ~1141 | Central state machine. Owns dictation, shortcut monitoring, screen capture, Claude API, ElevenLabs TTS, and overlay management. Tracks voice state (idle/listening/processing/responding), conversation history, model selection, cursor visibility, and the shapes currently drawn on screen. Coordinates the full push-to-talk → screenshot → Claude → per-segment TTS → drawing and pointing pipeline. |
| `MenuBarPanelManager.swift` | ~243 | NSStatusItem + custom NSPanel lifecycle. Creates the menu bar icon, manages the floating companion panel (show/hide/position), installs click-outside-to-dismiss monitor. |
| `CompanionPanelView.swift` | ~761 | SwiftUI panel content for the menu bar dropdown. Shows companion status, push-to-talk instructions, model picker (Sonnet/Opus), permissions UI, DM feedback button, and quit button. Dark aesthetic using `DS` design system. |
| `OverlayWindow.swift` | ~911 | Full-screen transparent overlay hosting the blue cursor, response text, waveform, and spinner, with the screen drawing layer beneath them. Handles cursor animation, element pointing with bezier arcs, multi-monitor coordinate mapping, and fade-out transitions. |
| `ScreenDrawingOverlayView.swift` | ~390 | SwiftUI layer that draws one screen's shapes as seeded hand-drawn strokes (`HandDrawnStroke`): rings, highlights, underlines, arrows, lines and polygons stroke on like a pen, a spotlight dims everything but one area, labels sit below their target and step badges on its top-left corner. Accent tone is the cursor blue; context tone is a thinner translucent white. Stays click-through. |
| `HandDrawnStroke.swift` | ~327 | Pure path logic for the overlay's pen look: a seeded random generator so a shape keeps its look on every redraw, and polylines for an overshooting ring that encloses its target, a jittered rounded box, a bowed underline and arrow, and jittered lines and polygons. |
| `ExplanationSegment.swift` | ~854 | The reply protocol, as pure logic: `ExplanationSegment` and `DrawingShape` types with validation at decode time, resolution of anchor targets (arrows stop just outside a target's frame), splitting streamed text into lines, the say-only history format, and conversion from screenshot pixels to overlay points and global AppKit coordinates. |
| `ScreenAnchor.swift` | ~409 | Pure logic for screen anchors, the on-screen controls and text lines with exact frames that Claude can target by id: frame conversion from accessibility (global top-left points) and Vision (normalized bottom-left) into screenshot pixels, building the capped, de-duplicated, numbered anchor list, and the per-screen element listing sent in the request. |
| `ScreenAnchorCollector.swift` | ~540 | Collects the screen anchors for one question: walks the frontmost app's accessibility tree (menu bar and windows, front to back, within a 300 ms and 4000-element budget) and runs Vision text recognition on each point-resolution capture, both off the main thread, then builds the capped list. Prints one summary line with counts and timings. |
| `ExplanationProtocolPrompt.swift` | ~105 | The companion system prompt that tells Claude to reply in the explanation segment protocol, to target listed elements by id, and to pick the mark by intent. A test decodes every example in it with the real decoder against a stand-in element list. |
| `OrderedSpeechQueue.swift` | ~174 | Value-type state machine for speaking an answer segment by segment: which speech requests to start, which segment's audio to play next, when the queue is finished, and what a failure interrupted. |
| `CompanionResponseOverlay.swift` | ~185 | SwiftUI view for the response text bubble and waveform displayed next to the cursor in the overlay. |
| `CompanionScreenCaptureUtility.swift` | ~201 | Multi-monitor screenshot capture using ScreenCaptureKit. Returns labeled image data for each connected display, with the geometry that maps screenshot coordinates onto that display. |
| `BuddyDictationManager.swift` | ~866 | Push-to-talk voice pipeline. Handles microphone capture via `AVAudioEngine`, provider-aware permission checks, keyboard/button dictation sessions, transcript finalization, shortcut parsing, contextual keyterms, and live audio-level reporting for waveform feedback. |
| `BuddyTranscriptionProvider.swift` | ~100 | Protocol surface and provider factory for voice transcription backends. Resolves provider based on `VoiceTranscriptionProvider` in Info.plist — AssemblyAI, OpenAI, or Apple Speech. |
| `AssemblyAIStreamingTranscriptionProvider.swift` | ~478 | Streaming transcription provider. Fetches temp tokens from the Cloudflare Worker, opens an AssemblyAI v3 websocket, streams PCM16 audio, tracks turn-based transcripts, and delivers finalized text on key-up. Shares a single URLSession across all sessions. |
| `BufferedAudioTranscriptionProvider.swift` | ~317 | Push-to-talk WAV upload for OpenAI or the local OpenRouter Worker. |
| `AppleSpeechTranscriptionProvider.swift` | ~147 | Local fallback transcription provider backed by Apple's Speech framework. |
| `BuddyAudioConversionSupport.swift` | ~108 | Audio conversion helpers. Converts live mic buffers to PCM16 mono audio and builds WAV payloads for upload-based providers. |
| `GlobalPushToTalkShortcutMonitor.swift` | ~142 | System-wide push-to-talk monitor. Owns the listen-only `CGEvent` tap and publishes press/release transitions and Escape presses. |
| `ClaudeAPI.swift` | ~284 | Claude vision API client with streaming (SSE) and non-streaming modes. The streaming call reports the reply's stop reason and lets its text callback abort the stream. TLS warmup optimization, image MIME detection, conversation history support. |
| `ClaudeStreamEvent.swift` | ~75 | Pure parser for one line of the Anthropic-format SSE stream: text deltas, the stop reason, a server error, and the end marker. |
| `OpenAIAPI.swift` | ~142 | OpenAI GPT vision API client. |
| `ElevenLabsTTSClient.swift` | ~247 | ElevenLabs TTS client. Takes an answer's segments one at a time, fetches their speech through the Worker proxy, and plays them in order via `AVAudioPlayer`, driven by `OrderedSpeechQueue`. Reports when each segment starts playing, lets the caller await the end of the queue or its failure, and exposes `isPlaying` for transient cursor scheduling. |
| `ElementLocationDetector.swift` | ~335 | Detects UI element locations in screenshots for cursor pointing. |
| `DesignSystem.swift` | ~880 | Design system tokens — colors, corner radii, shared styles. All UI references `DS.Colors`, `DS.CornerRadius`, etc. |
| `ClickyAnalytics.swift` | ~121 | PostHog analytics integration for usage tracking. |
| `WindowPositionManager.swift` | ~262 | Window placement logic, Screen Recording permission flow, and accessibility permission helpers. |
| `AppBundleConfiguration.swift` | ~28 | Runtime configuration reader for keys stored in the app bundle Info.plist. |
| `worker/src/index.ts` | ~142 | Cloudflare Worker proxy. Routes for chat, speech, OpenRouter transcription, and AssemblyAI temporary tokens. |
| `Package.swift` | ~50 | Swift package that builds only the pure-logic app files (`sources:` lists them) so their tests run with `swift test`. Not used to build the app. |
| `scripts/typecheck-app.sh` | ~61 | Type-checks the whole app target with the app's compiler settings, without `xcodebuild`. |

## Build & Run

```bash
# Open in Xcode
open leanring-buddy.xcodeproj

# Select the leanring-buddy scheme, set signing team, Cmd+R to build and run

# Known non-blocking warnings: Swift 6 concurrency warnings,
# deprecated onChange warning in OverlayWindow.swift. Do NOT attempt to fix these.
```

**Do NOT run `xcodebuild` from the terminal** — it invalidates TCC (Transparency, Consent, and Control) permissions and the app will need to re-request screen recording, accessibility, etc.

### Checks without Xcode

```bash
# Unit tests for the pure-logic files (Swift Testing). The same test files
# also belong to the Xcode test target.
swift test

# Type-check every file of the app target with the app's compiler settings.
# Needs one earlier Xcode build for the Swift package modules; set
# CLICKY_DERIVED_DATA_DIRECTORY to pick a specific DerivedData directory.
./scripts/typecheck-app.sh
```

A pure-logic file imports only Foundation and CoreGraphics and declares its types `nonisolated`, so it builds outside the app. To test a new one, add it to `sources:` of the `Clicky` target in `Package.swift` and its test file to the test target. `typecheck-app.sh` prints the known warnings listed above; a change should add none.

## Cloudflare Worker

```bash
cd worker
npm install

# Add secrets
npx wrangler secret put ANTHROPIC_API_KEY
npx wrangler secret put ASSEMBLYAI_API_KEY
npx wrangler secret put ELEVENLABS_API_KEY

# Deploy
npx wrangler deploy

# Local dev (create worker/.dev.vars with your keys)
npx wrangler dev

# Local dev behind an HTTP proxy: wrangler dev sends the Worker's own fetches
# without HTTPS_PROXY, so OpenRouter can refuse Claude by region (403).
# This routes them through the proxy instead (scripts/dev-through-proxy.mjs).
HTTPS_PROXY=<proxy URL> npm run dev:proxy
```

## Code Style & Conventions

### Variable and Method Naming

IMPORTANT: Follow these naming rules strictly. Clarity is the top priority.

- Be as clear and specific with variable and method names as possible
- **Optimize for clarity over concision.** A developer with zero context on the codebase should immediately understand what a variable or method does just from reading its name
- Use longer names when it improves clarity. Do NOT use single-character variable names
- Example: use `originalQuestionLastAnsweredDate` instead of `originalAnswered`
- When passing props or arguments to functions, keep the same names as the original variable. Do not shorten or abbreviate parameter names. If you have `currentCardData`, pass it as `currentCardData`, not `card` or `cardData`

### Code Clarity

- **Clear is better than clever.** Do not write functionality in fewer lines if it makes the code harder to understand
- Write more lines of code if additional lines improve readability and comprehension
- Make things so clear that someone with zero context would completely understand the variable names, method names, what things do, and why they exist
- When a variable or method name alone cannot fully explain something, add a comment explaining what is happening and why

### Swift/SwiftUI Conventions

- Use SwiftUI for all UI unless a feature is only supported in AppKit (e.g., `NSPanel` for floating windows)
- All UI state updates must be on `@MainActor`
- Use async/await for all asynchronous operations
- Comments should explain "why" not just "what", especially for non-obvious AppKit bridging
- AppKit `NSPanel`/`NSWindow` bridged into SwiftUI via `NSHostingView`
- All buttons must show a pointer cursor on hover
- For any interactive element, explicitly think through its hover behavior (cursor, visual feedback, and whether hover should communicate clickability)

### Do NOT

- Do not add features, refactor code, or make "improvements" beyond what was asked
- Do not add docstrings, comments, or type annotations to code you did not change
- Do not try to fix the known non-blocking warnings (Swift 6 concurrency, deprecated onChange)
- Do not rename the project directory or scheme (the "leanring" typo is intentional/legacy)
- Do not run `xcodebuild` from the terminal — it invalidates TCC permissions

## Git Workflow

- Branch naming: `feature/description` or `fix/description`
- Commit messages: imperative mood, concise, explain the "why" not the "what"
- Do not force-push to main
- This checkout is a personal fork. `origin` is the fork and `upstream` is `farzaa/clicky`. Push branches to `origin` and open pull requests against the fork's `main` (`gh pr create --repo <fork owner>/clicky`). Never push to `upstream` or open a pull request there: `gh` picks the parent repository of a fork by default, so pass `--repo` or run `gh repo set-default` first.

## Self-Update Instructions

<!-- AI agents: follow these instructions to keep this file accurate. -->

When you make changes to this project that affect the information in this file, update this file to reflect those changes. Specifically:

1. **New files**: Add new source files to the "Key Files" table with their purpose and approximate line count
2. **Deleted files**: Remove entries for files that no longer exist
3. **Architecture changes**: Update the architecture section if you introduce new patterns, frameworks, or significant structural changes
4. **Build changes**: Update build commands if the build process changes
5. **New conventions**: If the user establishes a new coding convention during a session, add it to the appropriate conventions section
6. **Line count drift**: If a file's line count changes significantly (>50 lines), update the approximate count in the Key Files table

Do NOT update this file for minor edits, bug fixes, or changes that don't affect the documented architecture or conventions.
