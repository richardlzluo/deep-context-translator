# Deep Context Translator for macOS: Spec & Implementation Plan

Status: **M0–M4 done (M3 and M4 built together); M5 in progress**, updated 2026-11-15
Source project: `~/workspace/deep_context_translate` (Chrome extension, MV3)

## 1. Goal

A native macOS app for **English learners**. It translates English text found anywhere on screen into your chosen language, using the surrounding text to choose the right meaning. It also explains the sentence structure, phrasal verbs, idioms and sayings in English.

It is a port of the Chrome extension, rebuilt around three ways to start a translation:

1. **Services menu**: right-click a selection, then *Services → Deep Context Translate*.
2. **Hold a key**: press and hold a configurable key or key combination. The app translates the selection, or the word under the mouse if nothing is selected.
3. **OCR fallback**: if there is no readable text under the mouse (an image, video, scanned PDF or remote desktop), the app reads that part of the screen and recognises the text.

## 2. Decisions made

| Topic | Decision |
|---|---|
| Distribution | Personal use for now. Non-sandboxed and compatible with the hardened runtime, with a stable bundle ID, so it can move to a Developer ID-signed, notarized DMG later. **Not** the Mac App Store. |
| Stack | Swift + SwiftUI + AppKit, **macOS 14+** |
| Source language | **English only** |
| Explanation language | **English** |
| Target language | Chosen in Settings from `language_list.csv`, default `Chinese (Simplified)`. No language switcher in the panel. |
| Surrounding text | Layered best effort: Accessibility API, then OCR around the target, then the selection alone |
| What the hold key translates | The word closest to the mouse pointer, plus its sentence. No selection needed. A selection is used instead only if the pointer is on it. |
| Hold key | Configurable modifier, default **either Option key** (left or right). Default hold time **400 ms**, adjustable. Pressing another key or clicking before then cancels. |
| On release | The panel **stays open** until you click elsewhere or press Esc |
| OCR | Automatic fallback only. No drag-a-region tool. Engine chosen in Settings (2026-11-15): **Apple Vision** (default, on-device), **Google Cloud Vision** (`TEXT_DETECTION`, own API key, falls back to Apple on failure) or **Claude** (reads a marked screenshot in the translation request: most accurate, several seconds). |
| LLM | Anthropic Claude, your own API key, stored in the **Keychain**. Model chosen in Settings (2026-12-17): `claude-haiku-5-5` (default) or `claude-opus-5-5` at standard speed (with server-side refusal fallback), effort `low`, streamed so the translation shows before the explanation. Switched from OpenAI on 2026-11-15; text moved from Opus to Haiku the same day for speed and cost, then to Opus 5.5 fast mode on 2026-11-30 at the user's choice, and back to Haiku (5.5) on 2026-12-08 because of the bill. |
| Panel features | Translation, sentence breakdown, phrase/idiom notes, **explanation toggle**, **TTS** (engine to be decided in M6, see §9) |
| History | None in v1 |
| Placement | Menu bar icon only (no Dock icon since 2026-11-15); Settings from its menu. Optional **Open at login** |
| Privacy | Built-in blocklist (password managers, secure text fields) plus a blocklist of apps you add |

### Extension features dropped
The review-request gate, the floating selection icon, the language switcher in the popup, and the duplicate settings form (popup + options).

## 3. User flows

### 3.1 Services menu
1. The user selects text in any app, right-clicks, and picks *Services → Deep Context Translate*. It can also be assigned a keyboard shortcut in System Settings → Keyboard → Shortcuts → Services.
2. macOS hands the app the selected text as a string, with nothing around it.
3. The app reads the surrounding text (§5.3). The source app is still frontmost, so its focused element can be read through the Accessibility API.
4. The panel opens next to the selection, or next to the mouse if the selection's position can't be found, and shows a loading state, then the result.

### 3.2 Hold key
1. The user holds the configured key. Nothing happens for 400 ms.
2. If any other key is pressed, a mouse button is clicked, or the key is released early, the gesture is cancelled and does nothing.
3. At 400 ms the app checks the blocklist (§7). If the app passes, it finds the target text under the mouse pointer: **the selection if the pointer is on it → the closest word → the frontmost app's selection (only if the pointer is on it, or the app can't say where it is) → OCR under the pointer** (§5).
4. The panel opens next to the target. It **stays open after the key is released**.
5. The panel closes when the user clicks outside it, presses Esc, or starts a new lookup.

### 3.3 OCR fallback
Triggered automatically in step 3 above when the Accessibility API yields neither a selection nor text under the cursor. The app captures a region around the cursor, recognises the text, and picks the word under the cursor plus its line or sentence (§5.4). The panel shows a small "read from screen (OCR)" badge so you know why the result may be noisy.

## 4. Architecture

```
App (SwiftUI App + AppDelegate)
├── MenuBarController          NSStatusItem: Pause/Resume, Settings…, Quit
├── Triggers
│   ├── ServicesProvider       NSServices handler → LookupRequest
│   └── HoldKeyMonitor         CGEventTap (listen-only) → LookupRequest
├── Acquisition                turns a trigger into a TextTarget
│   ├── AXReader               selection, text at point, surrounding text, bounds
│   ├── ScreenOCR              ScreenCaptureKit capture + Vision text recognition
│   ├── SentenceSegmenter      NLTokenizer word/sentence boundaries
│   └── PrivacyGate            blocklist + secure field check
├── Translation
│   ├── PromptBuilder          ported and reworked prompts (§6)
│   ├── AnthropicClient        Messages API (structured output, screenshot for OCR)
│   └── TranslationResult      decoded structured JSON
├── TTSPlayer                  AVAudioPlayer + in-memory LRU cache
├── PanelController            non-activating floating NSPanel hosting SwiftUI
├── Settings                   UserDefaults + KeychainStore
└── Permissions                Accessibility / Screen Recording status + onboarding
```

Core types:

```swift
struct TextTarget {
    var text: String            // the word or selection to translate
    var sentence: String?       // the sentence containing it
    var nearbyContext: String?  // about 100 characters each side
    var broaderContext: String? // up to about 3000 characters (paragraph / visible text)
    var anchorRect: CGRect?     // screen rect for positioning the panel
    var source: Source          // .services, .axSelection, .axUnderCursor, .ocr
    var appBundleID: String?
}
```

## 5. Text acquisition

### 5.1 Selection (hold key)
- Get the system-wide focused UI element from `AXUIElementCreateSystemWide()`, then read `kAXSelectedTextAttribute`.
- If it is not empty, that is the target. Use `kAXSelectedTextRangeAttribute` plus `kAXValueAttribute` for context, and `kAXBoundsForRangeParameterizedAttribute` for the panel's position.
- **Chromium and Electron**: set `AXEnhancedUserInterface` (Chrome) or `AXManualAccessibility` (Electron) on the app element once, so the app exposes its web content to the Accessibility API.

### 5.2 Word under cursor
As built: the element under the pointer and its ancestors are tried in turn. WebKit (Safari, Mail bodies) answers
`AXTextMarkerForPosition`, so the text is read around that marker. Plain text views answer `AXRangeForPosition`.
Chrome answers neither usefully (it returns 0 for `AXRangeForPosition`), so the character is found by binary search
over `AXBoundsForRange` on the text node, and the context is widened with `AXTextMarkerRangeForUIElement`.
`ContextExtractor.wordRange(nearest:in:)` picks the closest word, so a pointer between words or past a line's end still works.

Original plan:
- Call `AXUIElementCopyElementAtPosition` at the mouse location.
- Use `kAXRangeForPositionParameterizedAttribute` to get the character index, and `kAXStringForRangeParameterizedAttribute` or `kAXValueAttribute` to read the text around it.
- Use `NLTokenizer` (`.word`, `.sentence`) to expand that index into the word and its sentence.
- Use `kAXBoundsForRangeParameterizedAttribute` on the word for the panel's position.

### 5.3 Surrounding text, in priority order
1. **Accessibility API**: from the element's full value, take about 100 characters each side and up to 3000 characters around the target, cut at paragraph boundaries where possible. These are the same sizes the extension uses.
2. **OCR**: if the Accessibility API gives only the selected string (always the case for Services in apps that don't expose their text), capture a region around the anchor rect or cursor, recognise the text, and use the text block containing the target.
3. **None**: translate without context, using the extension's "without context" prompt.

### 5.4 OCR
- Capture with `SCScreenshotManager`, which requires the Screen Recording permission. Capture a region of about 900×400 pt centred on the cursor, clamped to the display, at native scale.
- Recognise with `VNRecognizeTextRequest`: `.accurate`, `recognitionLanguages = ["en-US"]`, language correction on.
- Find the observation under the cursor, then use `boundingBox(for:)` on candidate word ranges to choose the word. Merge vertically adjacent lines that look like one paragraph to rebuild the sentence.
- The rest of the recognised text becomes the broader context.
- In a virtual machine (`kern.hv_vmm_present`), use `.fast`: the accurate model needs the Neural Engine, which VMs don't have. On a real Mac, always `.accurate` (falling back to `.fast` only if it errors).
- Before OCR runs, the Accessibility API's answer must really be under the pointer. Over an image, WebKit snaps to the image's blank line or the nearest paragraph, so a reading counts only if its line has words and is within about a line's height (vertically) and three line heights (horizontally) of the pointer.
- Services: when the Accessibility API can't place the selection, find the selected text (case- and line-break-insensitive) in the OCR text nearest the pointer and use that as context.

## 6. Translation (reworked prompts)

The extension's three system prompts are carried over: with nearby + broader context, with broader context only, and without context. They are **rewritten for an English learner**, explicitly asking for:
- the translation of the target, chosen to fit the context
- a translation of the whole sentence
- the sentence's grammatical structure (main clause, subordinate clauses, what modifies what), in plain English
- every phrasal verb, idiom, saying or slang term in the sentence that touches the target, **including split phrasal verbs** ("turn the offer *down*"), each with its meaning and usage
- all explanations in English

Output uses Claude **structured outputs** (`output_config.format` with a `json_schema`), retrying without the schema if it's rejected. This replaces the extension's regex fallback.

OCR lookups (hold key, step 3) send the captured region as a PNG (scaled to at most 1568 px), with a red ring at the pointer, plus the on-device OCR text as a hint. The schema adds `selected_text`, the word Claude reads at the ring; the panel shows it in place of the on-device guess. An empty `selected_text` means no text there.

```json
{
  "translation": "string",
  "sentence_translation": "string | null",
  "structure": "string | null",
  "phrases": [{ "phrase": "string", "meaning": "string", "usage": "string" }],
  "explanation": "string"
}
```

Request settings are the same as the extension: `gpt-6-luna`, `reasoning_effort: "none"`, `max_completion_tokens` raised to about 1500 to fit the richer output. The model is a constant in one place.

## 7. Privacy gate
Runs before any text is read for the hold key, and before context is gathered for Services.
- **Secure fields**: skip if the focused element's role or subrole is `AXSecureTextField`.
- **Built-in blocklist** (bundle IDs): 1Password, Bitwarden, LastPass, Dashlane, Keeper, Apple Passwords, Keychain Access. These can be edited but not deleted.
- **User blocklist**: add apps from a picker in Settings.
- A blocked lookup shows a short "Disabled in <App>" message by the cursor. Nothing is sent to Anthropic.
- Pausing from the menu bar turns off the hold key entirely.

## 8. Panel UI
- A non-activating `NSPanel` (`.nonactivatingPanel`, floating level, joins all Spaces), so the app you're reading doesn't lose focus.
- Placed beside the anchor rect, flipped or clamped to stay on screen.
- Contents, top to bottom:
  - The original sentence with the target highlighted, plus a 🔊 button
  - **Translation**, large, plus a 🔊 button
  - Sentence translation
  - **Phrases & idioms**: cards, shown only if the list is not empty
  - **Structure / Explanation**: collapsible; the toggle state is saved
  - Footer: source badge (Selection / Under cursor / OCR) and a ⚙︎ button
- States: loading (skeleton), error (message plus a link to fix it, e.g. *Open Settings* for a 401), no API key (opens onboarding).
- Closes on Esc (event monitors), a click outside it, or a new lookup.
- **Follow-up chat** (added 2026-12-18, design C of the sketches): an **Ask** button in the header opens a 360 pt
  drawer to the right of the translation, always (near the screen's right edge the whole panel moves left). The panel
  goes to its full height. Claude gets the lookup (selection, sentence, context) and the answer in the system prompt,
  uses the translation model, and may use the web search server tool (`web_search_20260318`, direct calls, at most
  3 per question); cited sources are listed under the answer. Answers stream. A new lookup starts a new chat.
  With the drawer open the panel is resizable; the drawer takes the extra width, and the size is kept until quit.
  Setting *Open the follow-up chat with every lookup* (default on) opens the drawer with the panel; a question asked
  before the translation is done waits for it. Once the learner has typed or asked something, clicks in other apps
  don't close the panel.

## 9. TTS
**Open:** the extension used OpenAI `tts-1`, but the app now uses Anthropic, which has no text-to-speech API. Decide in M6: macOS's built-in voices (`AVSpeechSynthesizer`, free and offline) or a separate TTS service. Originally planned: Played with `AVAudioPlayer`. In-memory cache of the last 50 clips. A button shows a spinner while loading, and tapping it again stops playback.

## 10. Settings window
- Anthropic API key (Keychain), with a *Test* button
- Target language (from `language_list.csv`)
- Hold key recorder: left and right modifiers are distinguished, e.g. Right ⌥. Default: **either Option key** (was Left Option until 2026-11-30). (M3 ships a picker of single modifier keys; combinations can come later if needed.)
- Hold time slider, 200–1000 ms, default 400
- Show explanation by default
- Blocklist editor
- Permissions: Accessibility and Screen Recording status, with *Open System Settings* buttons
- Launch at login (`SMAppService`)
- Updates: check GitHub releases automatically (daily, default on), Check Now. A newer release is offered, then installed in place and relaunched (only from a copy outside the build folder).

## 11. Permissions & onboarding
On first launch, a short window walks through: API key → Accessibility (needed for the hold key and reading text) → Screen Recording (needed only for OCR; can be skipped). The Services menu works with no permissions at all, but then has no surrounding text.

To keep permissions across rebuilds, build signed with a free **Apple Development** certificate, not ad-hoc.

## 12. Milestones
| # | Deliverable | Done when |
|---|---|---|
| M0 | Project scaffold, menu bar + Dock, Settings, Keychain, language list | The app launches and stores the key and target language |
| M1 | OpenAIClient + reworked prompts + panel | Services menu → panel with translation, structure and phrases (no context yet) |
| M2 ✅ | AXReader: surrounding text for Services | Context appears in prompts for Safari, Notes, TextEdit, Mail (and Chrome) |
| M3 ✅ | HoldKeyMonitor + selection path | Holding Left ⌥ for 400 ms translates the word under the pointer (or the selection under it). Other keys cancel. |
| M4 ✅ | Word under cursor (built with M3) | Works in Safari, Chrome, Notes, Mail, Preview (text PDFs) |
| M5 | ScreenOCR fallback + OCR context | Works on an image in a browser, a paused video frame, a scanned PDF |
| M6 | TTS | Original and translation play, with caching |
| M7 | Privacy gate, onboarding, polish | Blocked apps do nothing. Fresh-install onboarding is clean. |

## 13. Testing
- **Unit tests**: context windowing, sentence and word expansion, prompt selection, JSON decoding, hold-key state machine (simulated events), blocklist matching.
- **Manual test matrix** (each trigger × each app): Safari, Chrome, Firefox, Notes, TextEdit, Mail, Pages, Preview (text and scanned PDFs), VS Code, Slack, Terminal, a YouTube frame, an image.

## 14. Known risks
- **Accessibility support varies by app.** Firefox, Terminal, some Electron apps and canvas-rendered apps expose little or nothing, so they will fall back to OCR more often than expected.
- **The event tap can be turned off by macOS** if a callback is slow. Re-enable it on `tapDisabledByTimeout`, and keep the callback trivial.
- **Fn/Globe** can't be monitored reliably and conflicts with system shortcuts. Leave it out of the key recorder.
- **The Services menu caches its entries.** A newly added service may need a logout or `/System/Library/CoreServices/pbs -update`.
- **OCR quality** on small or stylised text. Captures are taken at native retina scale.
- **Cost and latency**: the richer output uses more tokens. Measure in M1.

## 15. Open questions
1. ~~Fallback for apps that hide the selection.~~ **Decided: never simulate ⌘C or touch the clipboard.** If the Accessibility API can't read the selection, the hold key falls back to the word under the cursor, then OCR. In those apps, use the Services menu to translate an exact selection.
2. ~~Default hold key.~~ **Decided: Left Option; changed 2026-11-30 to either Option key.**
3. ~~Build workflow.~~ **Decided: an Xcode project generated by XcodeGen** from `project.yml`. The user builds and runs in Xcode and sends back errors and logs; Claude works in a Linux sandbox and cannot compile. The signing team lives in a gitignored `Config/Local.xcconfig`, so regenerating the project doesn't erase it.
4. **Sentence translation:** show it always, or only when the target is a single word or short phrase?
5. **Reasoning effort:** keep `none` for speed, or use `low` for better structure explanations? To be measured in M1.
