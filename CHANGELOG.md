# Changelog

## v0.0.10

### English

- Connect Pi in **Agent Summaries**, alongside Claude Code and Codex CLI. Chytanka reads only the marked final summary of a successful reply. Start a new Pi session or run `/reload` after connecting.
- Choose from three more OpenAI voices: Coral, Sage and Ash. They work for selections and for each agent, use the same API key and spend API credits.
- Pi summaries go to OpenAI when Pi uses an OpenAI voice, even with a local model. Chytanka asks first. Choose Lesya under **Pi · Voice** to keep speech on your Mac.
- After upgrading, macOS may require you to re-enable Chytanka under System Settings → Privacy & Security → Accessibility.

### Українською

- У **Висновках агентів** тепер можна підключити Pi, як Claude Code і Codex CLI. Читанка читає лише позначений підсумок успішної фінальної відповіді. Після підключення почніть нову сесію Pi або виконайте `/reload`.
- Додано ще три голоси OpenAI: Coral, Sage і Ash. Їх можна вибрати для виділеного тексту й окремо для кожного агента. Вони використовують той самий ключ API і витрачають кредити.
- Якщо для Pi вибрано голос OpenAI, висновки надсилаються до OpenAI навіть із локальною моделлю. Читанка спершу запитає згоду. Щоб озвучування лишалося на вашому Mac, виберіть Лесю в **Pi · Голос**.
- Після оновлення macOS може знову попросити дозвіл у Системних параметрах → Приватність і безпека → Доступність.

## v0.0.9

### English

- Pause reading from the menu bar and resume where you left off, even after changing the selection. Stop discards the rest. Small play and pause symbols keep the tryzub in place. The completion checkmark is gone.
- Settings now opens a separate window for speed, English translation and launch at login. Voice and Agent Summaries stay in the main menu.
- About shows the version and date. Select **Pronunciations** for the bundled CMU dictionary notice.
- **Check for Updates…** checks GitHub only when you ask. It never downloads or installs an update. For Homebrew installations, use `brew upgrade --cask chytanka` once the cask is available.
- After upgrading, macOS may require you to re-enable Chytanka under System Settings → Privacy & Security → Accessibility.

### Українською

- Поставте читання на паузу й продовжте з того самого місця, навіть якщо вже виділили інший текст. Зупинка скидає залишок. Маленькі індикатори відтворення й паузи не зсувають тризуб. Галочку завершення прибрано.
- Швидкість, переклад англійських виділень і запуск під час входу тепер в окремому вікні налаштувань. Голос і висновки агентів залишилися в головному меню.
- Вікно «Про Читанку» показує версію й дату. Натисніть «Вимова», щоб відкрити ліцензію словника CMU з пакета програми.
- **Перевірити оновлення…** звертається до GitHub лише на ваш запит. Читанка нічого не завантажує й не встановлює автоматично. Для встановленої через Homebrew копії виконайте `brew upgrade --cask chytanka`, коли оновлення з’явиться в каталозі.
- Після оновлення macOS може знову попросити дозвіл у Системних параметрах → Приватність і безпека → Доступність.

## v0.0.8

- Open **About Chytanka** for the version, date, GitHub and dictionary license. A menu bar checkmark shows when playback finishes. You can turn it off in the menu.
- Підменю **Про Читанку** показує версію, дату, GitHub і ліцензію словника. Після завершення читання в рядку меню з’являється галочка. Її можна вимкнути.

## v0.0.7 - 2026-12-19

### English

- Connect Claude Code and Codex CLI separately in **Agent Summaries**. Only marked final summaries are read. Restart the clients and review both Chytanka commands in Codex CLI `/hooks` before trusting them.
- **Voice** sets the default for selections and both agents. Each agent can use its own voice. Marin and Cedar send text to OpenAI and use API credits, including automatic summaries when enabled. Mixed local and cloud settings stay local unless you opt in.
- Clicking the menu bar icon keeps reading. Choose **Stop** to cancel. About shows the running version and its build or confirmed release date.
- After updating, macOS may require you to allow Chytanka again in **System Settings → Privacy & Security → Accessibility** for reading selections.

### Українською

- У **Висновках агентів** окремо підключіть Claude Code і Codex CLI. Читанка читає лише позначені підсумки фінальних відповідей. Перезапустіть клієнти й перевірте обидві команди Читанки в `/hooks` Codex CLI перед підтвердженням довіри.
- Меню **Голос** задає типовий голос для виділень та обох агентів. Кожному агенту можна вибрати окремий голос. Marin і Cedar надсилають текст до OpenAI й витрачають кредити API, зокрема на автоматичні висновки. За змішаних налаштувань Читанка залишає локальний голос до вашої згоди.
- Клік по іконці відкриває меню й зберігає читання. Для зупинки виберіть **Зупинити**. У «Про Читанку» видно поточну версію та дату збірки або підтвердженого випуску.
- Після оновлення для читання виділеного тексту macOS може знову попросити дозвіл у **Системних параметрах → Приватність і безпека → Доступність**.

## 0.0.6 - 2026-12-13

- Added OpenAI Cedar alongside Marin and a Ukrainian README.

- Optional translation of English selections into Ukrainian through OpenAI,
  off by default; Ukrainian and mixed text is never sent for translation.
- Marin, Cedar, and translated text are read sentence by sentence: playback
  starts with the first ready sentence while the next ones are prepared.

## 0.0.5 - 2026-12-13

- Optional OpenAI Marin voice using a user-provided API key stored in Keychain.
  Reading sends only the selected text; it does not use the microphone.
- Monochrome tryzub icons, a spoken shortcut hint under Read Selection, and a hover-to-stop control during playback.
- One reading speed setting for all voices, from 75% to 130%.
- An isolated Chytanka Dev build for local development.

## 0.0.4 - 2026-11-21

### Added

- English words are transliterated into Ukrainian letters by default, using the
  CMU Pronouncing Dictionary, so the Ukrainian voice reads them close to English.
- Voice menu: pick any installed Ukrainian voice, such as Lesya or Lesya
  (Enhanced). The best installed one is the default.
- Launch at Login and About Chytanka menu items.
- Update check against GitHub releases, with a Download and Install menu item.
- `install.sh update` and `install.sh uninstall`.
- npm package: `npx chytanka install`, `update`, `uninstall`.
- MIT license.
- English menu and alerts; Ukrainian when it is the preferred system language.

### Removed

- The English voice option for Latin-script words.

## 0.0.3 - 2026-11-21

### Added

- `install.sh` and a Homebrew cask in `ihororlovskyi/tap`.
- Alert with a link to the Accessibility settings when the permission is missing.
- Logs under the `com.ihororlovskyi.chytanka` subsystem.

### Fixed

- Reading silently did nothing after a rebuild: the build script now resets the
  stale Accessibility grant.

## 0.0.2 - 2026-11-21

### Changed

- Hot key is now Control-Escape, so it no longer clashes with the macOS
  built-in Speak Selection shortcut Option-Escape.

## 0.0.1 - 2026-11-21

### Added

- Menu bar app that reads the selected text aloud with the Ukrainian system voice.
- Global hot key Option-Escape: read the selection, press again to stop.
- Optional English voice for Latin-script words.
