# CLAUDE.md

Правила розробки **Pocket** — iPhone-хабу, у якому живуть мої особисті застосунки. Для людей і AI-асистентів.

## Головне правило

**Кожен застосунок живе тільки у власному репозиторії `pocket-<id>`. У хаб він потрапляє лише через контракт `HubModule` (pocket-kit) і запис в `apps.json`.**

- Не копіюй код застосунку в цей репозиторій і не пиши логіку конкретного застосунку в хабі. Нічого на зразок `if moduleID == "habits"`.
- Не редагуй `.modules/`: це одноразові копії, `make sync` їх перезапише. Зміни вноси в `../pocket-<id>` і перевіряй через `make local`.
- Застосунки не залежать один від одного. Якщо двом застосункам потрібне щось спільне, воно стає сервісом хабу, доступним через `ModuleContext` у pocket-kit.
- Новий застосунок створюй так: `make new-module ID=<id> NAME="<Назва>" GITHUB=1` (див. `docs/ADDING_AN_APP.md`).
- Опис нового застосунку від користувача означає новий репозиторій із шаблону, а не нову теку в хабі.

## Мови

- Код, імена, коментарі, повідомлення комітів — англійською.
- Документація (`docs/`, CLAUDE.md) — українською. `README.md` — англійською (для роботодавців), `README.uk.md` — українською; змінюючи README, оновлювати обидві мови.
- Тексти інтерфейсу — тільки через `Localizable.strings` у трьох мовах: `uk` (основна), `ru`, `en`. Набір ключів у всіх трьох файлах однаковий. Рядків UI прямо в коді немає.
- Хаб: `App/Resources/{uk,ru,en}.lproj/Localizable.strings`; тексти дозволів — `InfoPlist.strings`. Модулі: власний `Bundle.module`, ключі з префіксом `<id>.`.

## Межі

- `pocket-kit` — тільки контракт і сервіси для модулів (без UIKit, тести на macOS через `swift test`). Зміна публічного API торкається всіх модулів; несумісна зміна означає +1 у `CONTRACT_VERSION`, оновлення шаблону й `docs/ARCHITECTURE.md`.
- Хаб: `HubModel` (стан і навігація), `ModuleRegistration` (єдине місце type erasure), `Views/*`, `Services/*`. Спільна функціональність додається як сервіс у `ModuleContext`, а не як прямий виклик модуля.
- Сховища ізольовані: модуль має лише `context.defaults` і `context.storageDirectory`. Налаштування хабу мають префікс `hub.` в `UserDefaults.standard`.
- Тема системна: семантичні кольори, без `preferredColorScheme`. Акцентний колір — `AccentColor`.
- Ліміт 64 локальних сповіщень спільний для всіх модулів.
- Віджети модулів — лише через поле `widgets` у `pocket-module.json`; розширення `PocketWidgets` генерує `tools/pocket.py` (`add_widget_extension`). Дані для віджетів модуль тримає в `<App Group>/Modules/<id>/` (ключ `PocketAppGroup` в Info.plist).
- Сповіщення модулі надсилають тільки через `context.notifier`: назву, іконку, групу (`threadIdentifier` = id) і посилання `pockethub://<id>/<route>` додає `ModuleNotifier`, а не модуль. Тап і посилання маршрутизує `HubModel` (`handleNotificationResponse`, `open(_: ModuleLink)`), екран модуль відкриває в `onOpenRoute`. Формат не дублювати в модулях і не міняти лише в одному місці (див. розділ «Сповіщення» в `docs/ARCHITECTURE.md`).

## Згенероване (не редагувати, не комітити)

- `Pocket.xcodeproj` — з `project.yml` (`make project`). Налаштування проєкту — тільки в `project.yml` / `Config/*.xcconfig`.
- `Generated/modules.yml`, `App/Generated/ModuleRegistry.swift` — з `.modules/lock.json` (`tools/pocket.py generate`).
- Іконка хабу: `Generated/Icon.xcassets` — з іконок модулів (`tools/pocket.py icon`, `tools/make-icon.swift`). **Не малюй і не підміняй її вручну**: змінюй поле `icon` у `pocket-module.json` модуля, `hubIcon` в `apps.json` або сам скрипт. Компоновка повторює справжню папку iOS (фіксована сітка 3×3, заповнення згори); змінюючи її, порівнюй зі знімком справжньої папки в симуляторі.
- Особисте: `Config/Local.xcconfig` (Team ID), `Config/Local.mk` (назва iPhone), `apps.local.json` (id модулів, які завжди брати з робочих копій: `{"local": ["lexi-reader"]}`).

## Команди

```bash
make build      # симулятор, з поточних .modules (швидка перевірка компіляції)
make local      # робочі копії ../pocket-* → iPhone
make weekly     # GitHub → iPhone (тижневе оновлення)
make status     # що зібрано і коли спливає підпис
```

DEBUG-аргументи запуску: `-openModule <id>`, `-openLink pockethub://<id>/<route>`, `-notificationTap pockethub://<id>/<route>` (з `-openModule` — через 2 с поверх відкритого модуля).

`tools/pocket.py` — тільки стандартна бібліотека Python 3. Новий дозвіл у `ModulePermission` означає також новий запис у `PERMISSION_PLIST` (`tools/pocket.py`) і в трьох `InfoPlist.strings`.

## Процес

- Перед комітом хабу: `make build` без помилок і попереджень. Якщо телефон підключено, `make local` і ручна перевірка.
- Коміти невеликі й логічні, наказовий спосіб англійською («Add module search»).
- Змінюючи архітектуру чи контракт — онови `docs/ARCHITECTURE.md`; процес збирання — `README.md`; плани — `docs/ROADMAP.md`.

## Ідеї й пропозиції

- Не записуй у документацію, roadmap чи інструкції власні ідеї й пропозиції без підтвердження користувача.
- Справді вдалі ідеї пропонуй у чаті наприкінці роботи, коротко; у документацію записуй лише після згоди користувача.
- Вимогами й планами користувача документацію можна оновлювати без додаткового запиту.
