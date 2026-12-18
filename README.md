# Deep Context Translator

Point at an English word anywhere on your Mac, hold **⌥ Option**, and get a translation that fits the sentence
it's in.

Dictionaries give you every meaning of a word. Deep Context Translator reads the text around it and picks the
meaning that fits. In *"She turned the job offer **down**"* it tells you that *down* belongs to the phrasal verb
*turn down* (to refuse), not that it means a direction. It's made for people learning English, and translates
into any of about 250 languages.

Translations come from Anthropic's **Claude**, using your own API key.

## What you get

A small panel opens next to the word, without taking focus from the app you're in. It shows:

- **The translation** of the word or phrase, as it's used here
- **Pronunciation**: IPA and a Merriam-Webster respelling, e.g. `/rɪˈkɔrd/  \ri-ˈkȯrd\`, and a 🔊 button that reads it aloud
- **The whole sentence**, translated
- **Phrases & idioms** the word is part of, even when they're split up (*turned the offer **down***)
- **Structure & explanation**: how the sentence is put together and why the word means what it does here

The answer appears gradually as Claude writes it, translation first.

It works in most apps: Safari, Chrome, Mail, Notes, TextEdit, PDFs in Preview, and most other apps that show real text. Where there's no
text to read, such as an image, a paused video, a scanned PDF or a decorative font, it reads the screen instead (OCR).

## Requirements

- macOS 14 (Sonoma) or later, on Apple silicon or Intel
- An [Anthropic API key](https://console.anthropic.com) with some credit. Lookups cost about a tenth of a cent each
  (see [Costs](#costs)).
- Optional: a Google Cloud API key, for Google's text recognition or voices

## Install

Pre-built copies on the [Releases page](https://github.com/richardlzluo/deep-context-translator/releases) aren't
signed for other Macs yet (that needs Apple's Developer ID signing and notarization), so macOS won't open them on
your Mac. For now, build it yourself with Xcode. It's free and takes about 15 minutes the first time. See
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

The app lives in the **menu bar** at the top right of the screen. It has no Dock icon and doesn't appear in ⌘-Tab.

## Getting started

1. **Add your Anthropic API key.** On first launch, Settings opens by itself. Create a key at
   [console.anthropic.com](https://console.anthropic.com) → **API Keys** (it starts with `sk-ant-`), add credit under
   **Billing**, then paste it into **Anthropic** and click **Save Key**. It's stored in your macOS Keychain.
   If macOS asks whether the app may use your Keychain, click **Always Allow**.
2. **Choose your language** under **Translation → Translate into**.
3. **Allow Accessibility access.** Under **Permissions**, click **Allow…** next to *Accessibility*. macOS opens
   System Settings → Privacy & Security → Accessibility. Turn on **DeepContextTranslator**. The app uses this to
   notice the hold key and to read the text around the word you point at.
4. **Allow Screen Recording** (optional, for OCR). Click **Allow…** next to *Screen Recording*, turn the app on in
   System Settings, then quit and reopen the app. Without it, everything works except reading images and videos.
5. **Open at login** (optional): Settings → **General** → **Open at login**.

## How to use it

### Point and hold (the main way)

Put the mouse pointer on a word and hold **⌥ Option**, left or right, for about half a second. No need to click or
select anything. The window you point at doesn't even have to be in front.

- **A phrase:** select it first, then point at the selection and hold.
- **Close the panel:** press Esc, click ✕, or click anywhere else.
- Quick taps of ⌥, and ⌥ used in shortcuts or for typing accented letters (⌥E), are ignored.

You can change the key (⌥, ⌘, ⌃ or ⇧, left or right) and how long to hold it (0.2–1 second) under **Hold Key**.
To turn it off for a while, choose **Pause Hold Key** from the menu bar icon.

### Services menu

Select text, right-click it, and choose **Services → Deep Context Translate**. In some apps it appears directly in
the right-click menu. You can give it a keyboard shortcut in System Settings → Keyboard → **Keyboard Shortcuts…** →
**Services** → **Text**.

### Translate Clipboard

Copy some text, then click the menu bar icon → **Translate Clipboard**. This translates the text alone, without the
text around it.

## Reading text from the screen (OCR)

When there's no real text under the pointer (an image, a video, a scanned PDF, a game, some apps that draw their own
text), the hold key takes a picture of the area around the pointer and reads it. The panel then shows
**Read from screen (OCR)**. Choose how it reads under Settings → **Reading Text from the Screen (OCR)** → **Engine**:

| Engine | Speed | Accuracy | Privacy | Cost |
|---|---|---|---|---|
| **Apple Vision (on this Mac)** | Fastest | Good on ordinary text | Nothing leaves your Mac | Free |
| **Google Cloud Vision** | Under a second | Better on unusual fonts | Image sent to Google | 1,000 images a month free, then about $1.50 per 1,000 |
| **Claude (Anthropic)** | Several seconds | Best, even on logos and script fonts | Image sent to Anthropic | A little more than a normal lookup |

Only English text is recognised.

### Setting up Google Cloud (optional)

A Google Cloud key unlocks Google Cloud Vision for OCR and Google's natural-sounding voices for 🔊. Both use the same key.

1. Go to [console.cloud.google.com](https://console.cloud.google.com), sign in, and create a project (any name).
2. **Billing:** Google requires a billing account even for the free tier. Left menu → **Billing** → link or create one.
3. **Enable the APIs:** search the top bar for **Cloud Vision API** and click **Enable**. For voices, do the same for
   **Cloud Text-to-Speech API**.
4. **Create a key:** APIs & Services → **Credentials** → **+ Create credentials** → **API key**. Copy it (it starts
   with `AIza`).
5. **Restrict it** (recommended): click the key → *API restrictions* → **Restrict key** → tick the APIs you enabled → Save.
6. In the app's Settings, paste it into **Google Cloud (optional)** and click **Save Key**. Then pick
   **Google Cloud Vision** as the OCR engine and/or **Google Cloud Text-to-Speech** as the voice engine.

If Google fails for any reason, the app falls back to Apple's text recognition or the macOS voice.

## Listening to the pronunciation

The 🔊 button reads the original English aloud in American English. Click it again to stop. Under Settings →
**Speech** → **Voice engine**:

- **macOS voices (on this Mac)**: free and offline. The app uses the best US English voice you have installed. Better
  ones are a free download in System Settings → Accessibility → Spoken Content → System Voice → **Manage Voices…**
  (pick an *Enhanced* or *Premium* English (US) voice).
- **Google Cloud Text-to-Speech**: more natural voices. Choose one under **Voice** and try it with **Play Sample**.

## Settings at a glance

Open Settings from the menu bar icon → **Settings…**

| Section | What's there |
|---|---|
| **Anthropic** | Your Claude API key |
| **Google Cloud (optional)** | Key for Google Cloud Vision and Text-to-Speech |
| **General** | Open at login |
| **Updates** | Check for updates automatically, Check Now |
| **Translation** | Target language, Claude model, whether *Structure & explanation* starts expanded |
| **Hold Key** | Which key to hold, and for how long |
| **Reading Text from the Screen (OCR)** | OCR engine |
| **Speech** | Voice engine and voice |
| **Permissions** | Accessibility and Screen Recording status, with buttons to allow them |

## Costs

You pay Anthropic (and Google, if you use it) directly. You can see what you've spent at
[console.anthropic.com](https://console.anthropic.com) → **Usage**.

| Claude model (Settings → Translation → Model) | Price per million tokens (in / out) | Roughly per lookup |
|---|---|---|
| **Claude Haiku 5.5** (default) | $0.10 / $0.50 | a tenth of a cent |
| **Claude Opus 5.5** | $4 / $20 | about a cent, and a little slower |

## Privacy

- To translate, the app sends the word or phrase and the text around it (up to a few thousand characters of the page
  or document you're reading) to Anthropic.
- With the Apple Vision engine, screen pictures never leave your Mac. With Google Cloud Vision or Claude, a picture of
  the area around the pointer (about 900×400 points) is sent to that company, only for OCR lookups.
- Your API keys are kept in the macOS Keychain. The app never touches your clipboard, except when you choose
  **Translate Clipboard**.

## Updates

The app checks this repository's GitHub releases once a day (Settings → **Updates**), or when you choose
**Check for Updates…** from the menu bar icon. When there's a newer version, it asks first, then downloads it,
checks that it's signed by the same developer, installs it and relaunches. You can also skip a version.

## Troubleshooting

**Holding the key does nothing**
- Settings → **Permissions** should say *Accessibility: allowed*. If the switch in System Settings is on but the app
  says it isn't allowed, select the app in that list, remove it with **−**, then reopen the app and allow it again.
  This happens after the app is rebuilt or replaced with a differently signed copy.
- Check the menu bar icon isn't dimmed (paused). If so, choose **Resume Hold Key**.

**Chrome, VS Code, Slack and other Chromium or Electron apps**
They hide their text from other apps until asked. The app asks when you switch to one, so the first lookup right
after one starts may take a second or two longer.

**OCR does nothing**
- Settings → **Permissions** should say *Screen Recording: allowed*. macOS only applies this permission after the app
  restarts, so quit and reopen it.
- If the switch is on but the app says it isn't allowed, remove the app from the Screen Recording list with **−**,
  reopen it, and allow it again.
- Newer versions of macOS ask again every so often whether the app may keep recording the screen. Choose **Allow**.

**"Deep Context Translate" is missing from the Services menu**
macOS caches the Services list. Try these in order:
1. Make sure the app is running. It registers its service when it starts.
2. In Terminal, run `/System/Library/CoreServices/pbs -update`, then quit and reopen the app you're selecting text in.
3. System Settings → Keyboard → **Keyboard Shortcuts…** → **Services** → **Text**: tick **Deep Context Translate**.
4. Log out and back in.

**Something else went wrong**
The app logs what it's doing, and why a lookup failed. To watch, open Terminal and run:
```sh
/usr/bin/log stream --level debug --predicate 'subsystem == "com.richardluo.DeepContextTranslator"'
```
then try again. Use the full path `/usr/bin/log`: in the Mac's default shell, plain `log` is a different command.
Please include those lines, and the name of the app you were reading, when you
[report a problem](https://github.com/richardlzluo/deep-context-translator/issues).

## For developers

- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md): building, running, packaging and publishing releases
- [docs/TESTING.md](docs/TESTING.md): manual test checklists for each milestone
- [docs/SPEC.md](docs/SPEC.md): the full spec, design decisions and milestones

## License

[MIT](LICENSE).
