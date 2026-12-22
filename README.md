# Chytanka (Читанка)

[Українська](README.uk.md)

Tiny macOS menu bar app that reads the selected text aloud in Ukrainian.

Select text in any app and press **Control-Escape**. Press it again to stop.
Click the menu bar tryzub to open the menu. Choose **Read Selection** to hear
how to use the shortcut. Clicking the icon during playback opens the menu
without interrupting speech. The menu shows **Reading…** while active. Choose **Stop** to stop immediately. For any OpenAI voice,
Chytanka requests the fixed confirmation “Зупиняюся.” from OpenAI. It uses
a local voice if that request fails or takes longer than 700 ms. Local reading
always uses local confirmation. Starting a new reading cancels the prompt.
Click **About Chytanka** to open the macOS About window with the running version,
date, GitHub link and dictionary license.
Use **Pause** while reading and **Resume** to continue from the same position.
**Stop** discards the rest, even when paused. The position lasts only while
Chytanka is running. Pausing does not cancel a request already sent to OpenAI.
After playback, the usual menu bar icon returns.

English words are transliterated into Ukrainian letters, so the Ukrainian
voice reads them close to English pronunciation. Use **Voice** to choose Lesya or, once downloaded, Lesya (Enhanced).
Enable **Settings… → Launch at Login** to start Chytanka automatically.
Under **Settings… → Reading Speed**, choose one pace for Lesya and all OpenAI voices.
It applies to the next selection. Chytanka adjusts playback speed locally
for all OpenAI voices.

## Optional OpenAI voices

Chytanka uses a local Ukrainian voice by default. To try an OpenAI voice,
create a project API key in your OpenAI Platform organization and save it
under **Voice → Set or Remove OpenAI API Key…**. In the Voice menu, choose **Marin**, **Cedar**,
**Coral**, **Sage** or **Ash**. All five use the same key, stored
in the Mac's Keychain and kept private from the app's updater. Chytanka
remembers your choice across launches.

With an OpenAI voice selected, reading sends the selected text (up to 3,000 characters)
to OpenAI Realtime and uses your API credits. No microphone access is used.
It reads the original text rather than applying the offline transliteration
dictionary. Realtime can misread or paraphrase; use a local voice for private
text or whenever exact reading matters. OpenAI voices read sentence by
sentence: playback starts as soon as the first sentence is ready, while the
next ones are prepared. **Stop** cancels the request or
playback. Select Lesya to switch back, or remove the key from the Voice menu.

## Optional translation from English

**Settings… → Translate English Selections** is off by default. When you turn
it on, Chytanka explains that it sends each selection it recognizes as English
to OpenAI for translation, using the same API key and your credits. It then
reads the Ukrainian translation with the selected voice, starting with the
first finished sentence. Ukrainian and mixed text is read as is and is never
sent for translation; with the setting off, nothing is sent for translation.
**Stop** cancels the translation and the reading.

## Agent summaries

Open **Agent Summaries** and choose **Manage Connection…** for Claude Code,
Codex CLI or Pi. Review the proposed file and commands.
Choose **Connect**, then enable reading for that agent. All three switches start
off. Connecting and disconnecting work in the app without editing JSON.

- **Claude Code** uses `~/.claude/settings.json`. Connect keeps the standard
  Lesya Stop hook and adds Chytanka separately. Restart Claude Code.
  Disconnect removes only Chytanka. For an older connection that replaced
  Lesya, Disconnect restores Lesya unless it is already present.
- **Codex CLI** uses `~/.codex/hooks.json`. Restart the CLI and review both
  commands in [`/hooks`](https://developers.openai.com/codex/hooks/).
  Untrusted commands are skipped. Codex Desktop and cloud sessions are unverified.
- **Pi** (tested with CLI 1.10.0) loads `~/.pi/agent/extensions/chytanka.ts`.
  Start a new session or run `/reload` after connecting or disconnecting. The extension
  checks the switch at `before_agent_start` and forwards only the marked final paragraph
  after `agent_settled`. Interrupted runs, tool results and intermediate replies stay silent.
  With a shared or individual OpenAI voice, Pi summaries go to OpenAI for speech
  and use API credits even with local Ollama. Choose Lesya under **Pi · Voice** for local speech.
  Pi must load global extensions. A custom agent directory or `--no-extensions` skips this setup.
  If you move the app, disconnect and reconnect Pi to refresh its adapter path.
  If Chytanka reports a conflict, inspect `~/.pi/agent/extensions/chytanka.ts`.
  Move a customized file outside the extensions directory for safekeeping before reconnecting.

Disconnect and reconnect if you add Lesya later or previously used a preview build. This also updates old commands so a missing app cannot block prompts. For Claude Code and Codex CLI,
`UserPromptSubmit` asks the running app for that agent’s switch. A closed or
unresponsive app counts as off. Alongside Lesya, it also checks the existing
`LESYA_SUMMARY_ENABLED` flag without running or editing the script. It asks the
agent for a normal answer followed by one short Ukrainian paragraph per enabled
reader, separated by blank lines. Omit disabled readers. With both on, use this order:

> Підсумок для Читанки: Перевірки пройшли.
>
> Підсумок для Лесі: Збірка готова.

Lesya reads everything after its marker, so it must come last. Its own fallback
may say “Готово” if enabled without a marker. Instructions guide the model and
cannot guarantee compliance, especially with conflicting permanent instructions.
Stop only forwards the marked Chytanka paragraph. Historical Claude Stop commands
(`claude`, `claude-lesya`) retain the original Lesya marker until reconnected.

All three integrations use the default client configuration directories and
`/usr/bin/python3`. The adapter takes up to 600 characters from
`last_assistant_message` without opening a transcript. **Voice** sets the
default for manual reading and all three agents. In **Agent Summaries**, open
**Claude Code · Voice**, **Codex CLI · Voice** or **Pi · Voice** to choose a different voice
for just that agent. Choose **Use default voice** to follow future changes
to the default. If an explicitly selected local voice becomes unavailable,
that agent stays silent until the voice returns or you choose another one.

OpenAI voices send enabled summaries to OpenAI automatically and use API
credits. Confirm the affected sources when choosing an OpenAI voice or
returning to an OpenAI default. A local default leaves explicit cloud
choices in place. To keep all speech local, also reset those overrides or
remove the API key.

On upgrade from 0.0.6, confirm OpenAI again to share it with agents. Until then, reading stays local.
If one voice was local and the other was OpenAI, Chytanka selects
the local voice for all reading. Choose **Use OpenAI** to share the previous
cloud voice instead. When both used the same service, the selection voice wins.

**Stop** ends playback. Turning off one agent stops only that agent’s speech.
The app skips events while closed, busy, disabled or missing a voice. Within
60 seconds it ignores repeated Codex or Pi turn IDs or identical Claude replies
from the same session.

To remove an integration before moving or uninstalling Chytanka, choose
**Manage Connection… → Disconnect** and restart the agent. Chytanka backs up
existing files beside the original before saving, preserves other hooks and
status line settings, and refuses ambiguous reader commands. Keep the hidden
`.chytanka-*.bak` files private because they contain your previous settings.

## Install

If you installed Chytanka outside Homebrew, quit it and move the previous app out of /Applications first.

```sh
brew tap ihororlovskyi/tap
brew trust --cask ihororlovskyi/tap/chytanka
brew install --cask ihororlovskyi/tap/chytanka
```

The app is ad-hoc signed. Open Chytanka from /Applications and confirm the launch in Privacy & Security if prompted. Allow Accessibility for selection reading and check this permission after updates.

## Update

Choose **Check for Updates…** below Settings to compare this copy with the latest
stable GitHub release. Chytanka checks only on request. **Update to v…** shows
release details with a link to GitHub. The menu never installs anything.
For Homebrew installations, once the new version is available in the tap:

```sh
brew upgrade --cask chytanka
```

## Uninstall

```sh
brew uninstall --cask chytanka
```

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
entry. It does not reset Accessibility permissions.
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
node scripts/test-pi-events.mjs   # Node 24
python3 scripts/test-pi.py       # Pi CLI, isolated local model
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

Increment only the patch number for each release. Keep `CFBundleShortVersionString`
numeric (`0.0.N`). About and new Git tags use a single lowercase `v` (`v0.0.N`).
Leave existing tags unchanged. The installer expects `Chytanka-v0.0.N.zip` for a
`v0.0.N` tag.

Run `./scripts/build-app.sh --archive` to package a signed local ZIP without
resetting Accessibility. The build stamps `ChytankaBuildDate` in UTC. Only a
distributor with a verified publication date should set `ChytankaDistributionDate`
(`yyyy-MM-dd`) before signing. Otherwise About shows the build date.
