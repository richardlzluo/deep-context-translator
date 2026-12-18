# Deep Context Translator for macOS

A macOS port of the Deep Contextual Translate Chrome extension, for English learners.
See [docs/SPEC.md](docs/SPEC.md) for the full spec and milestones.

**Current milestone: M5 (OCR fallback), in progress on branch `m5-ocr`.** M3 + M4 (hold key, word under the pointer) are done.

It lives in the **menu bar** (top right of the screen), not the Dock: open Settings from the menu bar icon.
It can open automatically when you log in (Settings → General → **Open at login**).

Point at a word in any app and **hold ⌥ Option** (left or right; configurable) to translate it. No selection needed.
To translate a phrase, select it and point at the selection. You can also use the **Services menu**,
or translate the clipboard from the menu bar icon.
For both, the app reads the **text around the selection** through the macOS
Accessibility API, so it can pick the meaning that fits. This works in TextEdit, Notes, Mail,
Safari and Chrome. Where there's no text to read (an image, a video, a scanned PDF), the hold key reads
the screen instead (OCR), with the engine you choose in Settings: Apple Vision (on your Mac, free),
Google Cloud Vision, or Claude reading a screenshot. (Text selected somewhere else, such as the address bar, is ignored then.) Translations come
from **Anthropic's Claude** (Haiku 5.5 by default, or Opus 5.5, chosen in Settings), with your own API key. The panel shows the translation, the
pronunciation (IPA and Merriam-Webster), a translation of the whole sentence, phrasal verbs and idioms, and the
sentence structure. They stream in as Claude writes them, translation first. The 🔊 button reads the English aloud.

## One-time setup

1. **Install Xcode** from the Mac App Store, then open it once and let it install its components.
2. **Add your Apple ID to Xcode**: Xcode → Settings → Accounts → **+** → Apple ID.
   This is free, and creates the "Apple Development" certificate that signs the app.
   Stable signing means macOS remembers the permissions you grant the app across rebuilds.
3. **Install XcodeGen** (generates the Xcode project from `project.yml`):
   ```sh
   # Install Homebrew first if needed: https://brew.sh
   brew install xcodegen
   ```
4. **Set your signing team**:
   ```sh
   cd deep-context-translator   # the folder you cloned this repository into
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject
   ```
   Copy the 10-character value after `OU=` into `Config/Local.xcconfig` in place of `XXXXXXXXXX`.
5. **Get an Anthropic API key** at [console.anthropic.com](https://console.anthropic.com) → API Keys, and add credit under Billing.
   On first run the app opens Settings: paste the key there. It's kept in the macOS Keychain.

## Build and run

```sh
cd deep-context-translator   # the folder you cloned this repository into
xcodegen          # rerun whenever files are added or project.yml changes
open DeepContextTranslator.xcodeproj
```

In Xcode, press **▶ Run** (⌘R). Logs appear in the console at the bottom of the window
(View → Debug Area → Activate Console, ⇧⌘C).

If the build fails, copy the error from the Issue navigator (⌘5), or from the build log
(⌘9 → the latest build), and paste it back to Claude.

## Package and install

```sh
scripts/package.sh    # → build/Package/DeepContextTranslator-<version>.dmg
```

This makes a Release build (Apple silicon and Intel), signs it with your Apple Development certificate and puts it in
a DMG. Open the DMG and drag the app onto **Applications**, then open it from there. The version comes from
`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml`.

- The installed copy is a separate app as far as macOS permissions go. Grant **Accessibility** (and **Screen
  Recording** for OCR) again for `/Applications/DeepContextTranslator.app`. Quit the Xcode-run copy first, or both
  will answer the hold key. Your settings and API keys are shared, so there's nothing to re-enter. If macOS asks
  whether the app may use your Keychain, click **Always Allow**.
- For the Services menu to pick up the installed copy, run `/System/Library/CoreServices/pbs -update`.
- It's for this Mac only: without Developer ID signing and notarization ($99/year Apple Developer Program),
  other Macs will refuse to open it.

## Publish an update

The installed app checks this repository's [GitHub releases](https://github.com/richardlzluo/deep-context-translator/releases)
once a day (Settings → Updates → **Check for updates automatically**, on by default), or when you choose
**Check for Updates…** from the menu bar icon. When a newer release is out, it asks, downloads it, checks that it's
the same app signed by the same team, replaces itself and relaunches.

To publish one:

1. Raise `MARKETING_VERSION` in `project.yml` (e.g. `0.1.0` → `0.2.0`) and `CURRENT_PROJECT_VERSION`, merge to `main`,
   and pull.
2. Run `scripts/release.sh` on that commit. It runs `package.sh`, then `gh release create v<version>` with the `.zip`
   (what the updater installs) and the `.dmg`, and release notes generated from the merged pull requests.

- The tag must be `v` + `MARKETING_VERSION`; the app compares it with its own version. Drafts and pre-releases are ignored.
- Only a copy outside the build folder can update itself, i.e. the one in **Applications**. A copy run from Xcode
  checks, but offers to open the release page instead.
- The update is signed with the same certificate, so macOS keeps its Accessibility and Screen Recording permissions.

## What to check for automatic updates

Setup: install the current version from its DMG into Applications (see "Package and install").

1. **Settings → Updates** shows the version, **Check for updates automatically** (on) and **Check Now**.
   - [ ] With no newer release, **Check Now** (or the menu bar's **Check for Updates…**) says "You're up to date".
     Console: `Update check (asked): latest v…, running … → upToDate`.
2. Raise the version in `project.yml`, push, and run `scripts/release.sh`.
   - [ ] **Check for Updates…** offers the new version with its release notes: **Install and Relaunch**, **Later**,
     **Skip This Version**.
   - [ ] **Install and Relaunch**: the app quits and comes back within a few seconds; Settings shows the new version.
     Console: `Downloading DeepContextTranslator-….zip`, then `Installed …; relaunching`.
   - [ ] After the relaunch, the hold key still works without granting Accessibility again.
3. - [ ] **Skip This Version**: the automatic check stays quiet about it (`→ skipped`), but **Check Now** still offers it.
4. - [ ] From Xcode (⌘R), an available update offers **Open Release Page** instead of installing.

## What to check for the model choice

1. **Settings → Translation → Model** lists Claude Haiku 5.5 (the default) and Claude Opus 5.5. The note under it
   gives the price of the one chosen.
   - [ ] Choose Opus and look up a word. Console: `Lookup from …: … with claude-opus-5-5`, then
     `Claude (claude-opus-5-5, standard speed): …`. The answer takes a little longer than with Haiku.
   - [ ] Switch back to Haiku: the next lookup says `claude-haiku-5-5`. The choice is kept after quitting and reopening.
   - [ ] Opus costs $4 / $20 per million input/output tokens, about a cent a lookup (Haiku: about a tenth of a cent).

## What to check for the Settings window on small screens

- [ ] On a small screen (e.g. a 13" MacBook), Settings opens fully on screen, title bar included.
- [ ] Scrolling the Settings window reaches every section down to **Permissions**.
- [ ] Both API keys are at the top: **Anthropic**, then **Google Cloud (optional)**, which is always shown.
  With **Voice engine** set to Google Cloud, saving a Google key there loads the voice list under Speech.
- [ ] You can drag the bottom edge to make the window taller or shorter. Closing and reopening it keeps
  that height when it still fits the screen.

## What to check for streaming, pronunciation and speech

**Rerun `xcodegen` first** (new files: `JSONValue.swift`, `Speech/`, `SpeechEngine.swift`), then press ▶ Run.

0. **Either ⌥ key.** The default hold key is now **Either ⌥ Option (left or right)**. If you picked a key in
   Settings before, choose this one under **Key to hold**.
   - [ ] Holding Left ⌥ on a word translates it, and so does holding Right ⌥.
   - [ ] Holding one ⌥ and then pressing the other does nothing. So does ⌥ + a letter, or ⌘ then ⌥.
1. **Streaming.** Hold the key on a word in a long sentence (e.g. in Safari).
   - [ ] The panel opens small and grows smoothly as the sentence, phrases and explanation fill in below the
     translation, without flashing. A small spinner next to ✕ goes away when the answer is complete.
   - [ ] Console: `Claude (claude-haiku-5-5, standard speed): … first text after 0.xx s, done after x.xx s`.
2. **Pronunciation.** For a single word or a short phrase:
   - [ ] Under the original text you see IPA between slashes and a Merriam-Webster respelling between backslashes,
     e.g. `/rɪˈkɔrd/   \ri-ˈkȯrd\`. For "record" as a noun vs. a verb, the stress should move.
   - [ ] For a whole sentence (Services menu on a long selection), there's no pronunciation line.
3. **Speech.** Click the 🔊 button next to the original text.
   - [ ] It reads the word or phrase aloud in American English. Clicking again (now a ⏹ button) stops it.
   - [ ] Closing the panel (Esc) or starting a new lookup stops the speech.
   - [ ] For text read from the screen (OCR), the button appears once Claude has read the word.
   - Tip: better voices are free in System Settings → Accessibility → Spoken Content → System Voice → Manage Voices
     (English (US), "Enhanced" or "Premium"). The app picks the best one installed.
   - **Google voices (optional).** In the [Google Cloud console](https://console.cloud.google.com), open
     **APIs & Services → Library**, search for **Cloud Text-to-Speech API** and click **Enable** (same project as your
     Cloud Vision key). Then in Settings → **Speech**, choose **Google Cloud Text-to-Speech**. The **Google Cloud**
     section below it holds the key; it's the same one Cloud Vision uses, so if you saved it before it's already there.
   - [ ] The **Voice** list fills with names like "Charon (male)" and "Kore (female)" (Chirp 3 HD voices first).
     If you see "Couldn't load Google's voices: … API has not been used … or it is disabled", the API isn't enabled yet
     (it can take a minute after enabling).
   - [ ] **Play Sample** speaks in the chosen voice. In the panel, 🔊 shows a small spinner for a moment, then plays.
     Console: `Google Text-to-Speech (en-US-Chirp3-HD-…): … characters, … KB in 0.xx s`.
   - [ ] Clicking 🔊 again on the same word plays straight away (it's cached, so Google isn't charged twice).
   - [ ] If Google fails, it still speaks with the macOS voice, and the console says why.
4. **Cost.** Lookups use Claude Haiku 5.5, at $0.10 / $0.50 per million input/output tokens (until 2026-12-08 it was
   Opus 5.5 in fast mode, $8 / $40, which made a lookup cost several cents). A lookup now costs about a tenth of a
   cent. You can see spend at console.anthropic.com → Usage.

## What to check for M5

**Rerun `xcodegen` first** (new files), then press ▶ Run.

0. **Switch to an Anthropic key.** Translation now uses Anthropic's Claude instead of OpenAI.
   Create a key at [console.anthropic.com](https://console.anthropic.com) → **API Keys** (it starts with `sk-ant-`).
   You'll need to add credit under **Billing** first. Open Settings: the **Anthropic** section is empty, because the old
   OpenAI key isn't used any more. Paste the key and click **Save Key**.
   - [ ] Translate something with the Services menu or the hold key on normal text: it works as before.
     Console: `Claude (claude-haiku-5-5): … input, … output tokens, stop: end_turn` (`claude-opus-5-5` when the Claude OCR engine reads a screenshot).
   - The old OpenAI key is still in your Keychain. To remove it: open **Keychain Access**, search for
     `com.richardluo.DeepContextTranslator`, and delete the item named `openai_api_key`.

1. **Allow Screen Recording.** Open Settings (menu bar icon → Settings…). Under **Permissions** it should say
   *Screen Recording: not allowed*. Click **Allow…**: macOS may show a prompt, and opens
   System Settings → Privacy & Security → **Screen Recording** (called *Screen & System Audio Recording* on newer macOS).
   Turn on **DeepContextTranslator**. As with Accessibility, the copy Xcode builds is its own entry in that list.
   - If macOS says the app must quit and reopen, choose **Later**, then stop and run again from Xcode (⌘R).
   - [ ] Settings shows *Screen Recording: allowed*.
2. **Text in an image.** Open an image of English text in Safari or Chrome, e.g. a screenshot of a paragraph
   (⇧⌘4, then drag the file into a browser window). Point at a word in the image and hold **⌥ Option**.
   - [ ] The panel briefly shows the on-device guess (or *Reading the screen…*), then the word as Claude read it,
     with the translation, the sentence translation and **Read from screen (OCR)** under the word.
   - [ ] **Decorative fonts:** try a poster, a logo or a title in a script or display font. Claude should read the word correctly
     even when the on-device guess is wrong. Console: `Claude read "…" at the pointer (on-device OCR: "…")`.
   - [ ] Point at a part of an image with no text: the panel says *No English text found at the pointer*.
   - [ ] Console: `Hold key: trying OCR under the pointer in Safari`, then `OCR: 23 lines in a 900×400 pt region (capture … ms, total … ms)`
     and `Context from Safari via OCR …`.
   - [ ] Point at real text on the same page: it uses the Accessibility API as before (no OCR line, no badge).
3. **A paused video.** Pause a YouTube video on a frame with English subtitles or on-screen text, point at a word and hold.
   - [ ] It translates the word you pointed at.
4. **A scanned PDF.** Open a scanned PDF (one where you can't select the text) in Preview, point at a word and hold.
   - [ ] It translates the word, with its sentence. A word broken with a hyphen at a line end comes back whole.
5. **Services with OCR context.** In an app whose text the Accessibility API can't read (e.g. Firefox, or a Java/Qt app),
   select a phrase, right-click it → Services → Deep Context Translate.
   - [ ] The sentence translation appears. Console: `Context from … via OCR`.
   - This finds the selected text on screen near the mouse pointer, so keep the pointer near the selection.
6. **Without permission.** Turn Screen Recording off for the app, quit and run again. Point at an image and hold.
   - [ ] Nothing happens, and the console says *OCR skipped: Screen Recording isn't allowed*.
7. **OCR engines.** Settings → **Reading Text from the Screen (OCR)** → **Engine**. Try each one on the same
   decorative-font image and the same normal screenshot:
   - **Apple Vision (on this Mac):** the fastest; nothing leaves your Mac. In this virtual machine it can only use its
     less accurate mode, so decorative fonts come out wrong here. On a real Mac it's much better.
     - [ ] Settings shows **Mode: Fast (this Mac is a virtual machine)** under the engine picker (on a real Mac: **Accurate**).
     - [ ] Console: `OCR (Apple Vision): … lines … total … ms`. The panel shows the word straight away.
   - **Google Cloud Vision:** set it up as described below, paste the key, and click **Save Key**.
     - [ ] Console: `OCR (Google Cloud Vision): … lines …`. It reads decorative fonts much better than Apple Vision does here,
       and the total stays under about a second.
     - [ ] Remove the key (or turn off Wi-Fi): the console says *Google Cloud Vision failed …; using Apple Vision instead* and lookups still work.
   - **Claude (Anthropic):** the behaviour described in step 2. The most accurate, but takes several seconds.
   - Paste the `OCR (…)` lines and how each one felt back to me.
8. **Unit tests.** Product → **Test** (⌘U).
   - [ ] OCRLayoutTests, ScreenOCRRecognitionTests and PointerNearnessTests pass, as well as the earlier tests.

9. **Menu bar only.** Quit the app and run it again.
   - [ ] No icon appears in the Dock, and it's not in the ⌘-Tab app switcher. The menu bar icon is there.
   - [ ] Menu bar icon → **Settings…** opens Settings in front of other windows. ⌘V still pastes into the key fields.
   - [ ] Closing Settings leaves the app running in the menu bar.
10. **Open at login.** Settings → General → turn on **Open at login**.
    - [ ] System Settings → General → **Login Items** lists DeepContextTranslator. If Settings says to allow it there, click **Open…** and turn it on.
    - [ ] Log out and back in (Apple menu → Log Out): the menu bar icon appears without you opening the app.
    - Note: this registers the copy you're running. The copy Xcode builds lives in Xcode's build folder, so turn the option
      off before you delete that folder or switch to a different build, and on again from the copy you want to keep.
11. **OCR badge details.** After an OCR lookup, hold the pointer over **Read from screen (OCR)** in the panel.
    - [ ] The tooltip names the engine and mode, e.g. *Read from the screen by Apple Vision, fast mode*,
      *… by Google Cloud Vision*, or *… by Claude, from a screenshot (first guess by Apple Vision, fast mode)*.

**Setting up Google Cloud Vision** (one time, about 10 minutes):
1. Go to [console.cloud.google.com](https://console.cloud.google.com) and sign in with a Google account.
   Accept the terms and create a project when asked (any name, e.g. *Deep Context Translator*).
2. **Billing:** Google requires a billing account even for the free tier. Left menu → **Billing** → link or create one.
   The first 1,000 images a month are free, then about $1.50 per 1,000.
3. **Enable the API:** search the top bar for **Cloud Vision API**, open it, and click **Enable**.
4. **Create a key:** APIs & Services → **Credentials** → **+ Create credentials** → **API key**. Copy it (it starts with `AIza`).
5. **Restrict it** (recommended): click the key → under *API restrictions* choose **Restrict key** → tick **Cloud Vision API** → Save.
6. In the app: Settings → OCR → Engine **Google Cloud Vision**, paste the key, **Save Key**.
   If lookups say Google failed, the console line says why (e.g. the API isn't enabled yet: wait a minute after enabling it).

**Notes**
- With **Apple Vision**, nothing leaves your Mac. With **Google Cloud Vision** or **Claude**, a screenshot of the area around the pointer is sent to that company.
- With the Claude engine, a screenshot of the ~900×400 pt area around the pointer is sent to Anthropic with the request.
  Nothing is sent for normal text. Each such lookup costs a little more than a normal one because of the image.
- Only English text is recognised (SPEC §5.4), and very small or stylised text may come out wrong. That's what the badge is for.
- Apple Vision uses its **accurate** mode on a real Mac. In a virtual machine that mode can't run (there's no Neural Engine),
  so the app uses the faster, less accurate mode instead. The console says which, once per launch:
  *Apple Vision will use accurate mode* or *… fast mode (running in a virtual machine)*. In Settings, with Apple Vision
  selected, a **Mode** row shows *Accurate* (green) or *Fast (this Mac is a virtual machine)* (orange).

## What to check for M3 + M4 (done)

**Rerun `xcodegen` first** (new files), then press ▶ Run.
The hold key needs **Accessibility access** (see M2, step 1). Remember the Xcode copy has its own entry in that list.
If you changed the hold key in Settings while testing the earlier build, set it back to **Left ⌥ Option**.

1. **Point and hold.** In TextEdit, type *"She turned the job offer down because the pay was too low."*
   Without selecting anything, put the mouse pointer on **down** and hold **Left ⌥ Option** for about half a second.
   - [ ] The panel opens next to the word, translating **down**, with the sentence translation and **turn down** under Phrases & idioms.
   - [ ] It stays open after you let go. Esc or a click elsewhere closes it.
   - [ ] Console (⇧⌘C): `Hold key: word under the pointer in TextEdit`, then `Context from TextEdit via value …`.
2. **Closest word.** Point at the space just after a word, or just past the end of a line, and hold.
   - [ ] It picks the nearest word (the one on the left when it's a tie).
3. **Other apps.** Repeat in **Safari**, **Chrome**, **Mail** (a message body) and **Notes**.
   - [ ] Each one translates the word under the pointer with its sentence. Background windows work too, as long as the pointer is over text.
   - In Safari and Mail message bodies the panel opens at the pointer rather than at the word. That's expected.
4. **Selection.** Select *"turned the job offer down"*, point at the selection, and hold.
   - [ ] It translates the whole selection. Point at a word *outside* the selection: it translates that word instead.
5. **Things that must not trigger a lookup:**
   - [ ] A quick tap of Left ⌥ (shorter than the hold time).
   - [ ] Holding Left ⌥ and typing a letter (e.g. ⌥E for an accent): the character appears as usual, no panel.
   - [ ] Holding Left ⌥ and clicking (e.g. ⌥-click in Finder).
   - [ ] Holding **Right** ⌥, or ⌘ then Left ⌥ (a shortcut).
6. **Settings.** Under **Hold Key**, choose a different key (e.g. Right ⌘) and move **Hold for** to 800 ms.
   - [ ] The new key works straight away and takes noticeably longer. Left ⌥ no longer does anything.
7. **Pause.** Menu bar icon → **Pause Hold Key**.
   - [ ] The icon dims and holding the key does nothing. **Resume Hold Key** turns it back on.
   - [ ] The Services menu still works while paused.
8. **Without permission.** Turn the app off in System Settings → Accessibility, then quit and relaunch it.
   - [ ] Console: *Hold key is off until Accessibility access is granted*. Turn it back on: within a couple of seconds
     the console says *Hold key ready*, with no relaunch.
9. **Unit tests.** Product → **Test** (⌘U).
   - [ ] HoldKeyStateMachineTests, SelectionTrimmingTests, WordUnderPointerTests and ContextExtractorTests all pass.

If nothing happens, the console says why, e.g. *No text under the pointer in Preview (element: AXGroup)*.
Paste those lines back, along with the app name. Apps that draw their own text (some Electron apps, images,
videos, scanned PDFs) have nothing to read here; from M5 the app reads the screen for those (OCR).

## What to check for M2 (done)

**Rerun `xcodegen` first** (M2 adds new files and a unit test target), then press ▶ Run.

1. **Grant Accessibility access.** Open Settings (menu bar icon → Settings…). Under **Permissions** it should say
   *Accessibility: not allowed*. Click **Allow…**: macOS shows a prompt and opens
   System Settings → Privacy & Security → Accessibility. Turn on **DeepContextTranslator**.
   - [ ] Within a second or two, Settings shows *Accessibility: allowed* (no relaunch needed).
   - If the switch is on but Settings still says not allowed: remove the app from the list with **−**, run again, and re-allow.
     This happens when the app's signature changes, e.g. after changing the signing team.
2. **Context in each app.** Use a sentence where the word's meaning depends on context, e.g. select only
   **"down"** in *"She turned the job offer down because the pay was too low."* Then right-click → Services → Deep Context Translate.
   Do this in each of:
   - [ ] **TextEdit** (paste the sentence into a new document)
   - [ ] **Notes**
   - [ ] **Safari** (any web page with English text)
   - [ ] **Mail** (a received message, and a message you are writing)
   - [ ] **Chrome** (quit and reopen it first, to test a fresh start)

   For each one:
   - [ ] The panel opens **next to the selection**, not just at the mouse.
   - [ ] The sentence translation appears, and Phrases & idioms finds **turn down**.
   - [ ] In the Xcode console (⇧⌘C) there's a line like
     `Context from Google Chrome via textMarkers in 14 ms: sentence 76, nearby 193, broader 1127 characters`,
     and the "User prompt" shows *Nearby text* and *Sentence containing the selection*.
3. **Without permission.** Turn the app off in System Settings → Accessibility and translate again.
   - [ ] It still works, but translates the selection alone (console: *Accessibility access not granted*).
4. **Unit tests.** In Xcode, Product → **Test** (⌘U).
   - [ ] The test navigator (⌘6) shows all ContextExtractorTests passing.

If an app gives no context, the console says why (e.g. *No selection found in … (focused: AXGroup)*).
Please paste those lines back, along with the app name.

**Chrome and Electron apps** (VS Code, Slack) hide web content from the Accessibility API until another app
switches it on. The app does this whenever you switch to one of them, and before each lookup. Right after
Chrome launches, the first lookup may take a second or two longer (console: *Waiting for Google Chrome to build
its accessibility tree*).

### If OCR does nothing
- Check Settings → Permissions shows *Screen Recording: allowed*. macOS only applies a new Screen Recording permission
  after the app restarts, so quit it (or stop it in Xcode) and run again.
- Like Accessibility, the permission is tied to the app's signature. If the switch is on but Settings says not allowed,
  remove the app from the Screen Recording list with **−**, run again, and re-allow.
- Newer versions of macOS may ask again every so often whether the app can keep recording the screen. Choose **Allow**.

### Reading the app's log without Xcode
The same lines appear in Terminal with:
```sh
/usr/bin/log stream --level debug --predicate 'subsystem == "com.richardluo.DeepContextTranslator"'
```
Use the full path `/usr/bin/log`: in zsh (the Mac's default shell), plain `log` is a different, built-in command.

## What to check for M1

**Rerun `xcodegen` first**: M1 adds new files and the Services menu entry. Then press ▶ Run in Xcode.

1. **Clipboard (quickest test).** Copy an English sentence, e.g. *"She turned the job offer down because the pay was off the charts low."*
   Click the menu bar icon → **Translate Clipboard**.
   - [ ] A panel appears near the mouse showing "Translating…", then the result.
   - [ ] It shows the translation, Phrases & idioms (it should find **turn down** even though it is split), and Structure & explanation.
   - [ ] Esc, the ✕ button, or a click anywhere else closes it.
   - [ ] Collapsing "Structure & explanation" is remembered the next time.
2. **Services menu.** In Safari, Notes or TextEdit, select a word or sentence, right-click → **Services → Deep Context Translate**.
   (If an app has only a few services, the item may appear directly in the right-click menu instead of under Services.)
   - [ ] The same panel appears.
3. **Errors.**
   - [ ] Remove the key in Settings and translate: the panel says no key is set and offers **Open Settings**.

### If "Deep Context Translate" is missing from the Services menu
macOS caches the Services list. Try these in order:
1. Make sure the app is running (it registers its service on launch).
2. Run `/System/Library/CoreServices/pbs -update` in Terminal, then quit and reopen the app you're selecting text in.
3. System Settings → Keyboard → **Keyboard Shortcuts…** → **Services** → **Text**: tick **Deep Context Translate**.
   You can also give it a keyboard shortcut there.
4. Copy the built app into /Applications (in Xcode: Product → Show Build Folder in Finder → Products/Debug), launch it from there, and repeat step 2.
5. Last resort: log out and back in.

### Logs
While running from Xcode, the console (⇧⌘C) shows the full prompt sent to Claude and the raw reply.
That's useful for judging the quality of the prompts.

## What to check for M0

- [ ] The app launches, and its icon appears in the Dock **and** in the menu bar (the orange app icon in the Dock; a C with "A文" in the menu bar).
- [ ] On first launch the Settings window opens by itself.
- [ ] Pasting an API key (⌘V) and clicking **Save Key** shows "Saved".
- [ ] Quit (⌘Q) and relaunch: Settings no longer opens by itself, and the key field says "Saved. Paste a new key to replace it".
- [ ] The target language you pick is still selected after a relaunch.
- [ ] Closing the Settings window does not quit the app. The menu bar's **Settings…** reopens it. (Since M5 there's no Dock icon.)
- [ ] Optional: Keychain Access shows an item named `com.richardluo.DeepContextTranslator`.

## App icon
The icons in `DeepContextTranslator/Resources/Assets.xcassets` are generated from `imgs/icon.png`.
To regenerate them after changing that image:
```sh
python3 -m venv .venv && .venv/bin/pip install pillow   # first time only
.venv/bin/python scripts/make_icons.py
```

## License

[MIT](LICENSE).
