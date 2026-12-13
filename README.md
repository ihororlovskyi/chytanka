# Chytanka (Читанка)

[Українська](README.uk.md)

Tiny macOS menu bar app that reads the selected text aloud in Ukrainian.

Select text in any app and press **Control-Escape**. Press it again to stop.
Click the menu bar tryzub to open the menu. Choose **Read Selection** to hear
how to use the shortcut. During reading, hover over Play and click Stop to
end playback. **Right-click or Control-click** opens the menu at any time.
Voice prompts always use a local Ukrainian voice.

English words are transliterated into Ukrainian letters, so the Ukrainian
voice reads them close to English pronunciation. The menu picks the Ukrainian
voice (Lesya, or Lesya (Enhanced) once downloaded) and can launch the app at
login. Under **Reading Speed**, choose one pace for Lesya, Marin, and Cedar.
It applies to the next selection. Chytanka adjusts playback speed locally
for both OpenAI voices.

## Optional OpenAI voices

Chytanka uses a local Ukrainian voice by default. To try an OpenAI voice,
create a project API key in your OpenAI Platform organization and save it
under **Voice → Set or Remove OpenAI API Key…**. Then choose **OpenAI · Marin (AI)**
or **OpenAI · Cedar (AI)** in the Voice menu. Both use the same key, stored
in the Mac's Keychain and kept private from the app's updater. Chytanka
remembers your choice across launches.

With Marin or Cedar selected, reading sends the selected text (up to 3,000 characters)
to OpenAI Realtime and uses your API credits. No microphone access is used.
It reads the original text rather than applying the offline transliteration
dictionary. Realtime can misread or paraphrase; use a local voice for private
text or whenever exact reading matters. Marin and Cedar read sentence by
sentence: playback starts as soon as the first sentence is ready, while the
next ones are prepared. **Stop** cancels the request or
playback. Select Lesya to switch back, or remove the key from the Voice menu.

## Optional translation from English

**Translate English Selections** in the menu is off by default. When you turn
it on, Chytanka explains that it sends each selection it recognizes as English
to OpenAI for translation, using the same API key and your credits. It then
reads the Ukrainian translation with the selected voice, starting with the
first finished sentence. Ukrainian and mixed text is read as is and is never
sent for translation; with the setting off, nothing is sent for translation.
**Stop** cancels the translation and the reading.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/ihororlovskyi/chytanka/main/install.sh | sh
```

<details>
<summary>Install with Bun, npx, pnpm, or Homebrew</summary>

With Bun (no Node.js or `--trust` required):

```sh
bunx --bun chytanka@latest install
```

With npx (or `pnpm dlx`):

```sh
npx chytanka@latest install
```

With Homebrew:

```sh
brew tap ihororlovskyi/tap
brew trust --cask ihororlovskyi/tap/chytanka
brew install --cask chytanka
```

After a Homebrew install, open the app once from `/Applications` with
right-click → Open.

</details>

The app is ad-hoc signed. After installation, allow it in System Settings →
Privacy & Security → Accessibility.

## Update

```sh
curl -fsSL https://raw.githubusercontent.com/ihororlovskyi/chytanka/main/install.sh | sh -s -- update
```

<details>
<summary>Update from the app menu or with Bun, npx, pnpm, or Homebrew</summary>

When a newer release is out, the menu shows **Download and Install**: it
updates the app the same way it was installed (Homebrew or the install script)
and reopens it.

With Bun:

```sh
bunx --bun chytanka@latest update
```

With npx (or `pnpm dlx`):

```sh
npx chytanka@latest update
```

With Homebrew:

```sh
brew upgrade --cask chytanka
```

</details>

Use Homebrew to manage a Homebrew-installed copy. After every
update, allow the app again in System Settings → Privacy & Security →
Accessibility.

## Uninstall

```sh
curl -fsSL https://raw.githubusercontent.com/ihororlovskyi/chytanka/main/install.sh | sh -s -- uninstall
```

<details>
<summary>Uninstall with Bun, npx, pnpm, or Homebrew</summary>

With Bun:

```sh
bunx --bun chytanka@latest uninstall
```

With npx (or `pnpm dlx`):

```sh
npx chytanka@latest uninstall
```

With Homebrew:

```sh
brew uninstall --zap --cask chytanka
```

</details>

## Requirements

- macOS 14+, Apple Silicon.
- The Ukrainian system voice (Lesya): System Settings → Accessibility →
  Spoken Content → System Voice → Manage Voices. Lesya (Enhanced) sounds more
  natural.
- Accessibility permission, used to read the selection.

## Local development

From the repository root:

```sh
./scripts/dev-app.sh run    # incremental build, then start Chytanka Dev
./scripts/dev-app.sh stop   # stop this checkout's dev app only
./scripts/dev-app.sh build  # build without launching
```

The dev app lives in `build/Chytanka Dev.app`, not `/Applications`. Quit
the installed Chytanka once before starting the dev app so only one copy
registers Control-Escape. Subsequent runs replace only the dev build.
The dev app has its own Accessibility permission, settings, and Keychain
entry. It neither resets Accessibility permissions nor runs the updater.
Grant Accessibility to Chytanka Dev manually in System Settings.

The default ad-hoc signature can still cause macOS to request permission
again after a rebuild. If you have a persistent signing identity, use
`CHYTANKA_DEV_SIGN_IDENTITY='your signing identity' ./scripts/dev-app.sh run`
for every rebuild. Check that the signed builds have the same designated
requirement (`codesign -dr - "build/Chytanka Dev.app"`) and verify permission
retention on your Mac. Signing does not grant the initial permission.

## Build

```sh
swift test
./scripts/build-app.sh   # prints the path to build/Chytanka.app
open build/Chytanka.app
```

The app is ad-hoc signed, so an Accessibility grant does not survive a rebuild.
`build-app.sh` resets it, and the next launch asks again. When reading does
nothing, the app shows an alert that opens the Accessibility settings.

Logs: `log stream --predicate 'subsystem == "com.ihororlovskyi.chytanka"'`.

## Credits

Pronunciations come from the
[CMU Pronouncing Dictionary](https://github.com/cmusphinx/cmudict),
© Carnegie Mellon University, BSD-style license in `Resources/cmudict-LICENSE`.

## License

[MIT](LICENSE). The bundled pronunciation dictionary keeps its own license.

## Versioning

Versions are plain `0.0.1`, `0.0.2`, ... without a `v` prefix; only the patch
component grows.
