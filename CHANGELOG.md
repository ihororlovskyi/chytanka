# Changelog

## v0.0.14

### English

- **Voices** in **Settings** scrolls as a whole, together with **Reading Speed**, and shows two voices in a row.
- A star before the play button marks the default voice and replaces the **Voice** list. It does not depend on the checkbox, which only adds a voice to the random selection.
- **API** is a new tab of **Settings** with the keys of **OpenAI** and **Gemini** and the connections of the agents, which moved there from **Voices** and **Agents**. A key is pasted into its field right on the tab, and under the name of each provider it says whether macOS lets Chytanka read the key. **Access needs allow** opens the request of macOS.
- Only the sessions you start yourself are read aloud. Reviewers and other sessions that an agent or a program starts stay silent. Reconnect Pi once for this.
- Command-V works in the field of a key.
- **Cross-review: Start and Results** is a new switch on the **Agents** tab for the spoken status of a review. It is off at first and no longer depends on the switch of **Codex CLI**.

### Українською

- **Голоси** в **Налаштуваннях** прокручуються цілком, разом зі **Швидкістю читання**, і показують два голоси в рядку.
- Зірочка перед кнопкою прослуховування позначає типовий голос і замінює список **Голос**. Вона не залежить від позначки, яка лише додає голос у випадковий вибір.
- **API** - нова вкладка **Налаштувань** із ключами **OpenAI** та **Gemini** і підключеннями агентів, які переїхали туди з **Голосів** та **Агентів**. Ключ вставляють у поле просто на вкладці, а під назвою провайдера видно, чи дозволяє macOS Читанці його читати. **Доступ треба дозволити** відкриває запит macOS.
- Вголос читаються лише сесії, які запустили ви. Рецензенти й інші сесії, які запускає агент чи програма, мовчать. Для цього один раз підключіть Pi заново.
- У полі ключа працює Command-V.
- **Крос-рев’ю: початок і результати** - новий перемикач на вкладці **Агенти** для голосового статусу рев’ю. Спершу він вимкнений і більше не залежить від перемикача **Codex CLI**.

## v0.0.13

### English

- **Voices** in the menu and the voice lists in **Settings** are sorted by provider: **Apple (TTS)**, the local voices on your Mac, **OpenAI (AI)** and **Gemini (AI)** with its categories. Check marks lead to the chosen voice.
- **Voice** and **Reading Speed** moved from the **General** tab of **Settings** to the top of **Voices**.
- **Reading Speed** has three steps: 75%, 100% and 125%. A speed chosen earlier becomes the nearest one: 85% becomes 75%, 115% and 130% become 125%.
- **Read Selection** also puts the selected text on the clipboard and clears the selection in apps that allow it.
- Each reading adds a line to `~/Library/Logs/Chytanka/reading.log` on your Mac: the time, the source, the voice, the number of characters and, for an agent summary, the command that resumes its session. The text is never written.
- **Log** is a new tab of **Settings** with the latest readings. It copies the command that resumes a session, shows the file in Finder and clears the log.
- The sign `♆` of the **Chytanka Symbols** font is one cell wide, so selecting the text beside it in a terminal no longer hides a part of it. Install the font from the app again to get it.
- In a selection the sign `♆` is read as «Читанка».
- When macOS speaks the whole text but never reports the end, Chytanka now ends the reading by itself. Before, the icon kept showing a reading until you pressed **Stop**.

### Українською

- **Голоси** в меню та списки голосів у **Налаштуваннях** поділені за провайдерами: **Apple (TTS)**, локальні голоси на вашому Mac, **OpenAI (AI)** і **Gemini (AI)** з категоріями. Позначки ведуть до вибраного голосу.
- **Голос** і **Швидкість читання** перенесено з вкладки **Загальні** в **Налаштуваннях** на початок вкладки **Голоси**.
- **Швидкість читання** має три позначки: 75%, 100% і 125%. Вибрана раніше швидкість стає найближчою: 85% стає 75%, а 115% і 130% стають 125%.
- **Прочитати виділене** також кладе виділений текст у буфер обміну й знімає виділення там, де програма це дозволяє.
- Кожне читання додає рядок у `~/Library/Logs/Chytanka/reading.log` на вашому Mac: час, джерело, голос, кількість символів, а для висновку агента - команду, що продовжує його сесію. Сам текст не записується.
- **Журнал** - нова вкладка **Налаштувань** з останніми читаннями. Вона копіює команду, що продовжує сесію, показує файл у Finder і очищає журнал.
- Знак `♆` у шрифті **Chytanka Symbols** має ширину однієї клітинки, тому виділення тексту поруч у терміналі більше не ховає його частину. Щоб отримати зміну, установіть шрифт із програми ще раз.
- У виділеному тексті знак `♆` читається як «Читанка».
- Коли macOS вимовляє весь текст, але не повідомляє про кінець, Читанка тепер завершує читання сама. Раніше піктограма показувала читання, доки ви не натиснете **Зупинити**.

## v0.0.12

### English

- **Voices** is a new tab of **Settings**. It lists every voice by provider, plays a sample and lets you choose which voices take part in the random selection, one by one or a whole provider at once.
- **Agents** is a new tab of **Settings** with everything about agent summaries. **Translate English Selections** is now under **Launch at Login**.
- **Random Voice for Each Session** replaces **Random Local Voice for Each Session**. It picks only from the voices you checked. OpenAI voices join only after you check and confirm them.
- A session keeps its voice until it ends, and then another session can get it. Disconnect and reconnect Claude Code, Codex CLI and Pi once to turn this on.
- Optional HolosTTS voices already on your Mac work in the published app, without the internet. Chytanka finds the package by itself, ends its process after five quiet minutes and gives it no access to the network or to other apps.
- 70 Gemini voices in ten categories, from Tutor to Professional, with your own API key. Chytanka warns before the first text goes to Google and asks Google not to store it.
- About shows the version with `v` and no license row. The button in **Check for Updates…** is now **Check Again**.

### Українською

- **Голоси** - нова вкладка **Налаштувань**. Вона показує всі голоси за провайдерами, дає їх прослухати й вибрати, які з них беруть участь у випадковому виборі: по одному або всі голоси провайдера разом.
- **Агенти** - нова вкладка **Налаштувань** з усім про висновки агентів. **Перекладати англійське виділення** тепер під пунктом **Запускати під час входу**.
- **Випадковий голос для кожної сесії** замінює **Випадковий локальний голос для кожної сесії**. Він бере лише позначені голоси. Голоси OpenAI додаються тільки після позначки й підтвердження.
- Сесія тримає свій голос до завершення, а потім його може отримати інша. Щоб це запрацювало, один раз від’єднайте й підключіть знову Claude Code, Codex CLI та Pi.
- Необов’язкові голоси HolosTTS, які вже є на вашому Mac, працюють в опублікованій програмі без інтернету. Читанка сама знаходить пакет, завершує його процес після п’яти хвилин тиші й не дає йому доступу до мережі та інших програм.
- 70 голосів Gemini в десяти категоріях, від Tutor до Professional, із вашим ключем API. Читанка попереджає, перш ніж надіслати перший текст до Google, і просить його не зберігати.
- «Про Читанку» показує версію з `v` і без рядка ліцензії. Кнопка у вікні **Перевірити оновлення…** тепер називається **Перевірити ще раз**.

## v0.0.11

### English

- Agent summaries no longer get lost when several agents finish at once. They share one queue and are read one after another, with a second of silence between them. **Stop** and **Control-Escape** end the current one and drop the waiting ones.
- **Escape** pauses reading, and the next **Escape** continues from the same position. In the menu **Pause** is the visible row, and **Stop** takes its place while **Option** is held.
- **Fn-Control** is a second shortcut that reads the selection and stops, like **Control-Escape**. It acts when you release the keys, and only if nothing else was pressed.
- **Voices** in the menu opens a submenu with all voices, so you can change the default voice without opening Settings.
- Chytanka asks each agent to start its summary with the name of the repository, so you can tell several summaries in a row apart.
- Agent summaries follow a divider and start with one sign, `♆`, in place of a label in words. Install the bundled font **Chytanka Symbols** to see the figure of the app icon in its place. The sign is not read aloud, and the old label still works. Reconnect Pi to get the sign there.
- An agent summary is read even when the agent leaves a blank line after its label. If a labeled summary still cannot be read, the system log says so, without its text.
- Text selected in a terminal is read without a pause at the end of each wrapped line. Indents at the start of lines are ignored. Paragraphs and list items still end with a pause.
- Changing a voice no longer cuts off the agent summary being read. The next one uses the new voice.
- **Random Local Voice for Each Session** in **Agents & Voices** gives every agent session a voice of its own, so you can tell sessions apart by ear. It never picks a paid OpenAI voice. The option is off until you turn it on.
- Agent summaries never open a Keychain dialog. Without the OpenAI key, or when OpenAI does not answer, the local Ukrainian voice reads them.
- **Enabled** is the first row under About in the menu and the first setting. Switched off, Chytanka reads nothing, leaves its shortcuts to other apps and shows a gray icon. All other settings stay.
- One switch turns all agent summaries off without touching each agent’s settings or your own reading.
- **Settings** holds voice, reading speed, translation, launch at login and agent summaries. The menu is shorter.
- New blue glass app icon with the tryzub, and matching menu bar icons for idle, reading and paused.
- The ring of the menu bar icon moves smoothly while Chytanka reads and stands still on pause. With **Reduce Motion** on, its dashes do not move.
- About shows the version, commit and date, with links to the releases, the repository and the issue tracker.
- **Check for Updates…** shows the update command and can place it at the iTerm prompt without running it.
- After upgrading, macOS may require you to re-enable Chytanka under System Settings → Privacy & Security → Accessibility.

### Українською

- Висновки агентів більше не губляться, коли кілька агентів завершують роботу водночас. Вони потрапляють в одну чергу й звучать по черзі, із секундою тиші між ними. **Зупинити** і **Control–Escape** припиняють поточний і відкидають ті, що чекають.
- **Escape** призупиняє читання, а наступний **Escape** продовжує з того самого місця. У меню видно **Призупинити**, а **Зупинити** з’являється замість нього, поки тримаєте **Option**.
- **Fn–Control** - друге сполучення, яке читає виділене й зупиняє читання, як **Control–Escape**. Спрацьовує, коли відпускаєте клавіші, і лише якщо більше нічого не натиснуто.
- **Голоси** в меню відкривають підменю з усіма голосами, тож типовий голос можна змінити без вікна налаштувань.
- Читанка просить кожного агента починати висновок із назви репозиторію, щоб розрізняти кілька висновків поспіль.
- Висновки агентів стоять після роздільника й починаються з одного знака `♆` замість мітки словами. Установіть шрифт **Chytanka Symbols** із програми, щоб бачити на його місці фігуру з іконки. Уголос знак не читається, а стара мітка теж працює. Щоб знак з’явився в Pi, підключіть його знову.
- Висновок агента звучить і тоді, коли агент залишив порожній рядок після мітки. Якщо позначений висновок усе одно не вдалося прочитати, про це є запис у системному журналі, без тексту висновку.
- Текст, виділений у терміналі, читається без паузи наприкінці кожного перенесеного рядка. Відступи на початку рядків пропускаються. Після абзаців і пунктів списку пауза лишається.
- Зміна голосу більше не обриває висновок агента, який зараз звучить. Новий голос діє з наступного.
- **Випадковий локальний голос для кожної сесії** в **Агентах і голосах** дає кожній сесії агента власний голос, щоб розрізняти сесії на слух. Платних голосів OpenAI він не бере. Параметр вимкнений, доки ви його не ввімкнете.
- Висновки агентів ніколи не відкривають вікно Keychain. Без ключа OpenAI або коли OpenAI не відповідає, їх читає локальний український голос.
- **Увімкнено** - перший рядок меню під «Про Читанку» і перший параметр. Вимкнена Читанка нічого не читає, не перехоплює своїх сполучень клавіш і показує сірий значок. Решта налаштувань зберігається.
- Один перемикач вимикає всі висновки агентів і не змінює налаштувань кожного агента та вашого читання.
- У **Налаштуваннях** зібрано голос, швидкість читання, переклад, запуск під час входу та висновки агентів. Меню стало коротшим.
- Нова іконка із синього скла з тризубом і такі самі значки в смузі меню для спокою, читання й паузи.
- Контур значка в смузі меню плавно рухається під час читання й завмирає на паузі. З увімкненим **Зменшити рух** його штрихи нерухомі.
- «Про Читанку» показує версію, коміт і дату та посилання на релізи, репозиторій і трекер помилок.
- **Перевірити оновлення…** показує команду оновлення й може вставити її в iTerm без виконання.
- Після оновлення macOS може знову попросити дозвіл у Системних параметрах → Приватність і безпека → Доступність.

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
