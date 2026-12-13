# Читанка (Chytanka)

[English](README.md)

Читанка — невеликий застосунок у смузі меню macOS, який читає виділений
текст уголос українською.

Виділіть текст у будь-якому застосунку й натисніть **Control–Escape**.
Щоб зупинити читання, натисніть **Control–Escape** ще раз.

Натисніть тризуб у смузі меню й виберіть **Прочитати виділене**, щоб почути
підказку про сполучення клавіш. Під час читання наведіть вказівник на
значок відтворення ▶ і натисніть **Зупинити**. Щоб відкрити меню будь-коли,
клацніть значок **правою кнопкою миші** або **утримуючи Control**.
Підказки завжди звучать локальним українським голосом.

Читанка передає англійські слова українськими літерами, щоб їхня вимова
була близькою до англійської. У меню **Голос** виберіть **Lesya** або,
якщо вже завантажили покращений голос, **Lesya (Enhanced)**. Щоб Читанка
відкривалася автоматично, увімкніть **Запускати під час входу**.

У меню **Швидкість читання** виберіть спільний темп для Lesya, Marin і Cedar.
Зміна діятиме з наступного виділеного уривка. Для обох голосів OpenAI
Читанка регулює швидкість відтворення на вашому Mac.

## Додаткові голоси OpenAI

За замовчуванням Читанка читає локальним українським голосом.
Щоб спробувати один із голосів OpenAI, виконайте такі дії.

1. Створіть ключ API для проєкту у своїй організації на OpenAI Platform.
2. У Читанці відкрийте **Голос → Додати або видалити ключ OpenAI API…**
   і збережіть ключ.
3. У меню **Голос** виберіть **OpenAI · Marin (AI)** або **OpenAI · Cedar (AI)**.

Обидва голоси використовують той самий ключ. Читанка зберігає його у зв’язці
ключів macOS (Keychain) і не передає модулю оновлення застосунку.
Читанка запам’ятовує вибраний голос між запусками.

Коли ви вибираєте Marin або Cedar і запускаєте читання, Читанка надсилає виділений текст
(до 3 000 символів) до OpenAI Realtime і витрачає ваші кредити API.
Доступ до мікрофона не потрібен. Обидва голоси читають оригінальний текст без
локального словника транслітерації. Realtime може помилитися або
перефразувати текст. Для приватних текстів і коли важлива дослівність
вибирайте локальний голос.

Натисніть **Зупинити**, щоб скасувати запит або зупинити відтворення.
Щоб повернутися до локального читання, виберіть Lesya або видаліть ключ
у меню **Голос**.

## Встановлення

```sh
curl -fsSL https://raw.githubusercontent.com/ihororlovskyi/chytanka/main/install.sh | sh
```

<details>
<summary>Встановлення через Bun, npx, pnpm або Homebrew</summary>

Через Bun (без Node.js і прапорця `--trust`)

```sh
bunx --bun chytanka@latest install
```

Через npx (або `pnpm dlx`)

```sh
npx chytanka@latest install
```

Через Homebrew

```sh
brew tap ihororlovskyi/tap
brew trust --cask ihororlovskyi/tap/chytanka
brew install --cask chytanka
```

Після встановлення через Homebrew відкрийте теку `/Applications`,
клацніть Chytanka правою кнопкою миші й виберіть **Open**.
Це потрібно зробити лише один раз.

</details>

Застосунок має підпис ad hoc. Після встановлення відкрийте **System Settings →
Privacy & Security → Accessibility** і ввімкніть **Chytanka**, щоб застосунок
міг читати виділений текст.

## Оновлення

```sh
curl -fsSL https://raw.githubusercontent.com/ihororlovskyi/chytanka/main/install.sh | sh -s -- update
```

<details>
<summary>Оновлення з меню Читанки або через Bun, npx, pnpm чи Homebrew</summary>

Коли виходить нова версія, у меню з’являється пункт **Завантажити й встановити**.
Виберіть його, і Читанка оновиться тим самим способом, яким ви її встановили
(через Homebrew або скрипт встановлення), і запуститься знову.

Через Bun

```sh
bunx --bun chytanka@latest update
```

Через npx (або `pnpm dlx`)

```sh
npx chytanka@latest update
```

Через Homebrew

```sh
brew upgrade --cask chytanka
```

</details>

Якщо ви встановили Читанку через Homebrew, керуйте нею через Homebrew.
Після кожного оновлення знову надайте Читанці дозвіл у **System Settings →
Privacy & Security → Accessibility**.

## Видалення

```sh
curl -fsSL https://raw.githubusercontent.com/ihororlovskyi/chytanka/main/install.sh | sh -s -- uninstall
```

<details>
<summary>Видалення через Bun, npx, pnpm або Homebrew</summary>

Через Bun

```sh
bunx --bun chytanka@latest uninstall
```

Через npx (або `pnpm dlx`)

```sh
npx chytanka@latest uninstall
```

Через Homebrew

```sh
brew uninstall --zap --cask chytanka
```

</details>

## Вимоги

1. Mac із процесором Apple Silicon і macOS 14 або новішою версією.
2. Український системний голос Lesya. Щоб завантажити його, відкрийте
   **System Settings → Accessibility → Spoken Content → System Voice →
   Manage Voices**. Голос Lesya (Enhanced) звучить природніше.
3. Дозвіл Accessibility для читання виділеного тексту.

## Локальна розробка

Виконуйте команди з кореневої теки репозиторію.

```sh
./scripts/dev-app.sh run    # incremental build, then start Chytanka Dev
./scripts/dev-app.sh stop   # stop this checkout's dev app only
./scripts/dev-app.sh build  # build without launching
```

Версія для розробки зберігається в `build/Chytanka Dev.app` окремо від
Читанки в `/Applications`. Перед першим запуском Chytanka Dev завершіть
роботу встановленої Читанки, щоб лише одна копія зареєструвала сполучення
**Control–Escape**. Наступні запуски замінюють лише збірку для розробки.

Chytanka Dev має окремі налаштування, запис у зв’язці ключів і дозвіл
Accessibility. Вона не скидає дозволи Accessibility і не запускає модуль
оновлення. Надайте Chytanka Dev дозвіл Accessibility вручну в System Settings.

Через стандартний підпис ad hoc macOS може знову запитувати дозвіл після
повторної збірки. Якщо у вас є постійний ідентифікатор підпису, щоразу
збирайте застосунок командою
`CHYTANKA_DEV_SIGN_IDENTITY='your signing identity' ./scripts/dev-app.sh run`.
За допомогою `codesign -dr - "build/Chytanka Dev.app"` перевірте, чи мають
підписані збірки однакову вимогу до ідентифікації (designated requirement).
Переконайтеся, що дозвіл зберігається на вашому Mac. Уперше дозвіл
потрібно надати вручну навіть за наявності підпису.

## Збірка

```sh
swift test
./scripts/build-app.sh   # prints the path to build/Chytanka.app
open build/Chytanka.app
```

Через підпис ad hoc дозвіл Accessibility втрачається після повторної збірки.
Скрипт `build-app.sh` скидає дозвіл, і під час наступного запуску Читанка
запитує його знову. Якщо читання не починається, Читанка показує
повідомлення, з якого можна відкрити налаштування Accessibility.

Щоб переглянути журнал, виконайте
`log stream --predicate 'subsystem == "com.ihororlovskyi.chytanka"'`.

## Джерело вимови

Дані про вимову взято зі словника
[CMU Pronouncing Dictionary](https://github.com/cmusphinx/cmudict),
© Carnegie Mellon University. Текст ліцензії типу BSD міститься у файлі
`Resources/cmudict-LICENSE`.

## Ліцензія

[MIT](LICENSE). Словник вимови, що входить до складу Читанки, має власну ліцензію.

## Нумерація версій

Версії мають вигляд `0.0.1`, `0.0.2`, … без префікса `v`.
З кожним випуском збільшується лише третє число (patch).
