# Developing Deep Context Translator

How to build, run, package and release the app. For what it does and how to use it, see the [README](../README.md).
The full spec and milestones are in [SPEC.md](SPEC.md); manual test checklists are in [TESTING.md](TESTING.md).

**Current milestone: M5 (OCR fallback), in progress.** M0–M4 are done.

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


## Reading the app's log without Xcode
The same lines appear in Terminal with:
```sh
/usr/bin/log stream --level debug --predicate 'subsystem == "com.richardluo.DeepContextTranslator"'
```
Use the full path `/usr/bin/log`: in zsh (the Mac's default shell), plain `log` is a different, built-in command.


## Logs in Xcode
While running from Xcode, the console (⇧⌘C) shows the full prompt sent to Claude and the raw reply.
That's useful for judging the quality of the prompts.


## App icon
The icons in `DeepContextTranslator/Resources/Assets.xcassets` are generated from `imgs/icon.png`.
To regenerate them after changing that image:
```sh
python3 -m venv .venv && .venv/bin/pip install pillow   # first time only
.venv/bin/python scripts/make_icons.py
```

