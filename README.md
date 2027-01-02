# Chytanka (Читанка)

[Українська](README.uk.md)

Tiny macOS menu bar app that reads the selected text aloud in Ukrainian.

Select text in any app and press **Control-Escape**. Press it again to stop.
**Fn-Control** does the same: press both keys and release them without
pressing anything else.
The selected text also goes to the clipboard, and Chytanka clears the selection in apps that allow it through
Accessibility.
Click the menu bar tryzub to open the menu. Choose **Read Selection** to read
the selected text without the shortcut. Clicking the icon during playback opens the menu
without interrupting speech. Hold **Option** and choose **Stop** to stop immediately. When it stops
your own reading with an OpenAI voice,
Chytanka requests the fixed confirmation “Зупиняюся.” from OpenAI. It uses
a local voice if that request fails or takes longer than 700 ms. Local reading
always uses local confirmation. Agent summaries stop without a confirmation.
Starting a new reading cancels the prompt.
Click **About Chytanka** to see the version, commit, build date and links to
the releases, the repository and the issue tracker. After a manual update check
that found a newer version, About also shows **Update available**.
Press **Escape** in any app while Chytanka reads to pause, and once more to
continue from the same position. **Pause** and **Resume** in the menu do the same.
The app you are in receives the key too. **Stop** and **Control-Escape** discard
the rest, even when paused. The position lasts only while Chytanka is running.
While the menu is open, hold **Option** to see **Stop** in place of **Pause** or
**Resume**. Pausing does not cancel a request already sent to OpenAI.
After playback, the usual menu bar icon returns.

**Enabled**, under About in the menu and first in Settings, switches the whole app off and
on. While it is off, the icon is gray, nothing is read and the shortcuts do nothing.

English words are transliterated into Ukrainian letters, so the Ukrainian
voice reads them close to English pronunciation. In **Settings… → Voices** click the star of Lesya or, once
downloaded, Lesya (Enhanced): the voice with the filled star is the default one.
**Voices** in the menu changes the same default voice without opening Settings. Both are sorted by provider:
Apple, the optional local voices, OpenAI and Gemini. Check marks in the menu lead to the chosen voice.
Enable **Settings… → Launch at Login** to start Chytanka automatically.
Under **Settings… → Voices → Reading Speed**, choose one pace, 75%, 100% or 125%, for Lesya and all OpenAI voices.
It applies to the next selection. Chytanka adjusts playback speed locally
for all OpenAI voices.

## Optional OpenAI voices

Chytanka uses a local Ukrainian voice by default. To try an OpenAI voice,
create a project API key in your OpenAI Platform organization, paste it
into the field **OpenAI** in **Settings… → API** and click **Save**. Then open **Voices** and click the star of **Marin**, **Cedar**,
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
playback. Select Lesya to switch back, or remove the key with **Remove Key → OpenAI** in **Settings… → API**.

## Optional Gemini voices

Chytanka offers 70 voices of Gemini 3.8 Flash-Lite TTS, sorted by the use cases of Google AI Studio: Tutor, Commercial
Voiceover, Instructional, Podcast, Storyteller, Digital Assistant, Call Center, Concierge, Tech Support and Professional.
They are under **Gemini (AI)** in the voice lists and in the same categories under **Settings… → Voices**.
Create an API key in Google AI Studio, paste it into the field **Gemini** in **Settings… → API** and click **Save**. It is stored in the Mac's Keychain, apart from the
OpenAI key. Google does not list Ukrainian among the languages of this model, although it reads Ukrainian text, so
listen to a sample first.

With a Gemini voice selected, Chytanka sends the text it reads (up to 3,000 characters) to Google and asks it not to
store the request. Turn billing on for the project of your key before you send anything private: without it Google may
use the text to improve its products, and people may read it. Chytanka does not limit the cost, so watch it in
Google AI Studio. An agent summary is one request. When Gemini refuses or does not start within 15 seconds,
the local Ukrainian voice reads the summary. **Stop** is confirmed by the local voice.

## Optional HolosTTS voices

Chytanka can read with HolosTTS voices that work on your Mac without the internet. They are not part of
the app, and Chytanka downloads nothing. When a compatible package is already in
`~/Library/Application Support/Chytanka`, its voices appear in the voice lists and under **Settings… → Voices**:

- `holos` holds `config.json` (format `holos-mlx`, version 1), `model.safetensors` and `voices.npz`;
- `holos-runtime` holds `.venv`, the Python that it uses and the `stanza` folder. All files must
  be inside these two folders, and neither folder may be a link.

Personal voices from Holosy on the same Mac appear too. Chytanka only reads these files. It starts the
HolosTTS process when you choose one of its voices, and ends it after five quiet minutes. The process holds about
1.2 GB of memory, for a moment up to 2.6 GB with long sentences, and has no access to the network, to other apps or to your other files.
If HolosTTS fails, no other voice reads in its place. These voices join the random selection only when you check them.

## Optional translation from English

**Settings… → Translate English Selections** is off by default. When you turn
it on, Chytanka explains that it sends each selection it recognizes as English
to OpenAI for translation, using the same API key and your credits. It then
reads the Ukrainian translation with the selected voice, starting with the
first finished sentence. Ukrainian and mixed text is read as is and is never
sent for translation; with the setting off, nothing is sent for translation.
**Stop** cancels the translation and the reading.

## Agent summaries

Turn on **Settings… → Agents → Agent Summaries**, open **API** and choose **Manage Connection…** for Claude Code,
Codex CLI or Pi. Review the proposed file and commands.
Choose **Connect**, then enable reading for that agent in **Agents**. All three switches start
off. Connecting and disconnecting work in the app without editing JSON.

- **Claude Code** uses `~/.claude/settings.json`. Connect keeps the standard
  Lesya Stop hook and adds Chytanka separately. Restart Claude Code.
  Disconnect removes only Chytanka. For an older connection that replaced
  Lesya, Disconnect restores Lesya unless it is already present.
- **Codex CLI** uses `~/.codex/hooks.json`. Restart the CLI and review the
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
agent for a normal answer, then a divider and one short Ukrainian paragraph per enabled
reader, separated by blank lines. Omit disabled readers. With both on, use this order:

```text
---

♆ Читанка. Перевірки пройшли.

Підсумок для Лесі:
Збірка готова.
```

Lesya reads everything after its marker, so it must come last. Its own fallback
may say “Готово” if enabled without a marker. Instructions guide the model and
cannot guarantee compliance, especially with conflicting permanent instructions.
Stop only forwards the marked Chytanka paragraph. Historical Claude Stop commands
(`claude`, `claude-lesya`) retain the original Lesya marker until reconnected.
The earlier Chytanka label, `Підсумок для Читанки:`, still works. A Pi extension connected
before v0.0.11 keeps using it until you disconnect and reconnect Pi.

A terminal shows `♆` as a small trident. To see the figure of the Chytanka icon in its
place, install `ChytankaSymbols.ttf` from `/Applications/Chytanka.app/Contents/Resources`
and put it before the usual font of the terminal. In the settings of VS Code:

```json
"terminal.integrated.fontFamily": "'Chytanka Symbols', Menlo"
```

All three integrations use the default client configuration directories and
`/usr/bin/python3`. The adapter takes up to 600 characters from
`last_assistant_message` without opening a transcript. The star in
**Settings… → Voices** sets the default for manual reading and all three agents. In **Settings… → Agents**, open
**Claude Code · Voice**, **Codex CLI · Voice** or **Pi · Voice** to choose a different voice
for just that agent. Choose **Use Default Voice** to follow future changes
to the default. If an explicitly selected local voice becomes unavailable,
that agent stays silent until the voice returns or you choose another one.

Turn on **Random Voice for Each Session** in the same place to tell sessions
apart by ear. Each agent session gets a random voice that no other active
session has, and keeps it until the session ends, also after Chytanka restarts. While
the option is on, the voices chosen for each agent wait unchanged. When there are
more sessions than voices, the one unheard for the longest time is used again.
Disconnect and reconnect an agent connected before v0.0.12, so that it reports the end of a
session. Without that its voice becomes free only when other sessions need it.

**Settings… → Voices** lists all voices by provider. Check a voice to include it in the random
selection, or check the title of a provider or a category to include all its voices. The star beside it is a separate choice: the one default voice. Press the triangle to hear a voice. At first only the Apple voices are checked. A voice of OpenAI or Gemini
joins when you check it and confirm that summaries may be sent to that provider, and it is picked only while its
key can be used. A voice you uncheck can still be chosen by hand. When no checked voice is ready, each agent is
read with its own voice. A sample of an OpenAI or Gemini voice sends one fixed sentence and uses API credits.

A new build may need your permission to read the OpenAI key. Agent summaries
never open the macOS password dialog: until you allow it, the local Ukrainian
voice reads them, and **Settings… → API** shows **Access needs allow** under
**OpenAI**. The dialog appears only after a click on it or when you read a selection with an OpenAI voice. The
local voice also reads a summary when OpenAI does not start within 15 seconds or
the request fails. After a failure in the middle it reads only what was not heard yet.

OpenAI voices send enabled summaries to OpenAI automatically and use API
credits. Confirm the affected sources when choosing an OpenAI voice or
returning to an OpenAI default. A local default leaves explicit cloud
choices in place. To keep all speech local, also reset those overrides or
remove the API key.

On upgrade from 0.0.6, confirm OpenAI again to share it with agents. Until then, reading stays local.
If one voice was local and the other was OpenAI, Chytanka selects
the local voice for all reading. Choose **Use OpenAI** to share the previous
cloud voice instead. When both used the same service, the selection voice wins.

Summaries from all agents share one queue and are read one after another, in
the order they arrive, with a second of silence between them. At each prompt
Chytanka asks the agent to start with the name of the repository it reports on,
so you can tell the summaries apart. They wait while you read a selection or while reading is
paused. **Stop** and **Control-Escape** end the current summary and
drop the waiting ones. **Escape** pauses and keeps them. Turning **Agent Summaries** off does the same and leaves
your own reading alone. Turning off one agent removes only its summaries.

Only the sessions you start yourself are read. A session that another agent or a program starts, such as a reviewer
run with `claude -p`, `codex exec` or `pi -p`, stays silent. Reconnect Pi after the update to v0.0.13 for this.
These commands stay silent when you type them yourself too. So does Codex or Pi in a terminal that an agent opened.
A review skill can also report the start and the results of a review. To hear them, turn on
**Settings… → Agents → Cross-review: Start and Results**. It is off at first and changes nothing for your own sessions.

The app ignores events while closed, disabled or missing a voice. Within 60
seconds it ignores a repeated delivery of the same reply.

To remove an integration before moving or uninstalling Chytanka, choose
**Settings… → API → Manage Connection… → Disconnect** and restart the agent. Chytanka backs up
existing files beside the original before saving, preserves other hooks and
status line settings, and refuses ambiguous reader commands. Keep the hidden
`.chytanka-*.bak` files private because they contain your previous settings.

## Reading log

Each reading adds one line to `~/Library/Logs/Chytanka/reading.log`: the date and time, the source, the voice and the
number of characters. The text itself is never written there. An agent summary also gets the command that opens its
session again, such as `claude --resume …`, `codex resume …` or `pi --session …`, with the folder of the session.
When a cloud voice fails and the local one goes on, the line names the voices that read and the reason.
The file stays on your Mac, and only your account can read it. **Settings… → Log** shows the latest readings, copies the
command of a session and clears the log.

## Install

If you installed Chytanka outside Homebrew, quit it and move the previous app out of /Applications first.

```sh
brew tap ihororlovskyi/tap
brew trust --cask ihororlovskyi/tap/chytanka
brew install --cask ihororlovskyi/tap/chytanka
```

The app is ad-hoc signed. Open Chytanka from /Applications and confirm the launch in Privacy & Security if prompted. Allow Accessibility for selection reading and check this permission after updates.

## Update

<details>
<summary>How to update</summary>

Choose **Check for Updates…** to compare this copy with the latest stable GitHub
release. Chytanka checks only on request and never installs anything. When there
is a new version, the window shows the update command for your installation.
**Run in Terminal** puts it at the iTerm prompt without running it. With other
terminals, copy the command. For Homebrew installations, once the new version is
available in the tap:

```sh
brew update && brew upgrade --cask chytanka
```

Allow Accessibility again after updating.

</details>

## Uninstall

<details>
<summary>How to uninstall</summary>

```sh
brew uninstall --cask chytanka
```

</details>

## Requirements

- macOS 14+, Apple Silicon.
- The Ukrainian system voice (Lesya): System Settings → Accessibility →
  Spoken Content → System Voice → Manage Voices. Lesya (Enhanced) sounds more
  natural.
- Accessibility permission, used to read the selection.

## Build

```sh
swift test
node scripts/test-pi-events.mjs   # Node 24
python3 scripts/test-pi.py       # Pi CLI, isolated local model
./scripts/build-app.sh   # prints the path to build/Chytanka.app
./scripts/vm-test.sh run         # Tart: install, update and remove the app in a clean macOS VM
./scripts/vm-test.sh functional  # Tart: use the app there, see scripts/vm/README.md
open build/Chytanka.app
```

Quit the installed Chytanka before you open this copy: two running copies both
answer Control-Escape.

The app is ad-hoc signed, so an Accessibility grant does not survive a rebuild,
although System Settings can still show it as on. `build-app.sh` does not touch
permissions, because the copy in `/Applications` shares them. To make macOS ask
again, reset the grant for both copies and open the app:

```sh
tccutil reset Accessibility com.ihororlovskyi.chytanka
```

When reading does nothing, the app shows an alert that opens the Accessibility
settings.

Technical log, without the text: `log stream --predicate 'subsystem == "com.ihororlovskyi.chytanka"'`.

## Credits

Pronunciations come from the
[CMU Pronouncing Dictionary](https://github.com/cmusphinx/cmudict),
© Carnegie Mellon University, BSD-style license in `Resources/cmudict-LICENSE`.

## License

[MIT](LICENSE). The bundled pronunciation dictionary keeps its own license.

## Versioning

Increment only the patch number for each release. Keep `CFBundleShortVersionString`
numeric (`0.0.N`). The app shows the version with a lowercase `v` (`v0.0.N`).
Leave existing tags unchanged. From v0.0.12 the installer finds a release by a tag with or without
the `v`. Tag v0.0.12 itself with the `v`: copies from v0.0.7 to v0.0.11 look only for such a tag. The archive
is always `Chytanka-v0.0.N.zip`.

Run `./scripts/build-app.sh --archive` to package a signed local ZIP.
`./scripts/build-app.sh --rc 1` builds release candidate 1 of a clean commit into
`build/rc/Chytanka.app`. The build stamps the commit and the UTC date that About
shows.

Candidates are signed with the maintainer's own certificate, so that macOS keeps
Accessibility from one candidate to the next. To build one yourself, set
`CHYTANKA_SIGN_IDENTITY` to your code signing certificate, or to `-` for an ad-hoc
signature.
