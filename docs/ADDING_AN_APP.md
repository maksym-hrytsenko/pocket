# Як додати новий застосунок

Новий застосунок — це новий репозиторій `pocket-<id>` поруч із хабом (`~/Projects/pocket-<id>`). Код хабу при цьому не змінюється, змінюється лише `apps.json`.

## Швидкий шлях (шаблон)

```bash
cd ~/Projects/Pocket
make new-module ID=habits NAME="Звички" GITHUB=1
```

Команда:
1. створює `../pocket-habits` із шаблону `Templates/Module`: `Package.swift`, `pocket-module.json`, точку входу `HabitsAppModule`, перший екран, тексти uk/ru/en, тест, README, CLAUDE.md, Makefile;
2. робить перший коміт;
3. з `GITHUB=1` створює приватний репозиторій `maksym-hrytsenko/pocket-habits` і пушить його;
4. додає запис в `apps.json` хабу.

Далі:

```bash
make local          # зібрати хаб з робочою копією нового застосунку й поставити на iPhone
```

Коли застосунок готовий: коміт і `git push` у його репозиторії, коміт `apps.json` у хабі. Відтоді `make weekly` тягне його з GitHub.

Додаткові параметри: `python3 tools/pocket.py new-module --help` (`--product`, `--repo-name`, `--dir`, `--no-register`).

## Вручну (або для наявного проєкту)

1. **Репозиторій** `pocket-<id>` із `Package.swift`:
   ```swift
   // swift-tools-version:6.0
   let package = Package(
       name: "pocket-<id>",
       defaultLocalization: "uk",
       platforms: [.iOS(.v17)],
       products: [.library(name: "<Product>", targets: ["<Product>"])],
       dependencies: [.package(name: "pocket-kit", path: "../pocket-kit")],
       targets: [
           .target(name: "<Product>",
                   dependencies: [.product(name: "PocketKit", package: "pocket-kit")],
                   resources: [.process("Resources")]),
       ]
   )
   ```
2. **`pocket-module.json`** у корені (опис полів — у [ARCHITECTURE.md](ARCHITECTURE.md#pocket-modulejson-корінь-репозиторію-модуля)). Поле `icon` — та сама іконка, що в `ModuleIcon` маніфесту: з неї хаб автоматично збирає свою іконку-папку.
3. **Точка входу**: публічний тип, що реалізує `HubModule` (див. `pocket-demo/Sources/DemoApp/DemoAppModule.swift`).
4. **Тексти**: `Sources/<Product>/Resources/{uk,ru,en}.lproj/Localizable.strings`, ключі з префіксом `<id>.`, використання через `String(localized: "...", bundle: .module)` / `Text("...", bundle: .module)`.
5. **Реєстрація в хабі**: запис в `apps.json`:
   ```json
   { "id": "<id>", "repo": "https://github.com/maksym-hrytsenko/pocket-<id>.git", "ref": "main", "localPath": "../pocket-<id>" }
   ```
   `ref` — гілка або тег. Щоб тимчасово вимкнути застосунок, додай `"enabled": false`.
6. `make local` (робоча копія) або `make weekly` (з GitHub). **Іконка хабу оновиться сама**: поки застосунків не більше 9, новий з'являється на ній; порядок і кількість — `hubIcon` в `apps.json`.

## Перенесення наявного застосунку (наприклад, 20·20·20)

1. Логіку й екрани перенеси в пакет `pocket-<id>`. `@main`, `App`, `AppDelegate` і `Info.plist` не переносяться: їх замінює хаб.
2. `UserDefaults.standard` → `context.defaults`; файли → `context.storageDirectory`; `UNUserNotificationCenter` → `context.notifier` (див. нижче «Сповіщення»).
3. `NavigationStack` у корені прибери (або обери `presentation: .fullScreen` і додай кнопку `context.exitToHub()`).
4. Ключі Info.plist (камера тощо) перетвори на `permissions` у `pocket-module.json`.
5. Колишню іконку застосунку поклади в ресурси модуля (наприклад, `Resources/Media.xcassets/<Product>Icon.imageset`) і вкажи її і в `ModuleIcon(image:bundle:…)`, і в полі `icon` у `pocket-module.json`.
6. Фонове доплановування — `context.onRefresh` у `HubModule.didLaunch`; файли, що відкриваються в застосунку, — `documentTypes` + `context.onOpenFile`. Віджети — поле `widgets` у `pocket-module.json` (див. «Віджети» в [ARCHITECTURE.md](ARCHITECTURE.md#віджети)); інші розширення поки не входять у контракт.
7. Перевір перед встановленням: дані старого окремого застосунку **не переносяться автоматично** (інший bundle ID). Якщо вони потрібні, спочатку експортуй їх.

## Сповіщення

Хаб сам оформлює сповіщення кожного застосунку: назва застосунку в заголовку, його іконка праворуч, окрема група, тап відкриває застосунок. Модуль лише передає зміст і, за потреби, екран:

1. Надсилай тільки через `context.notifier.schedule(id:title:body:trigger:route:userInfo:category:)`. Не викликай `UNUserNotificationCenter` напряму, не додавай назву застосунку в `title` (вона вже в заголовку) і не задавай `thread`.
2. `title` — що сталося («Час пройтися»), `body` — деталі.
3. `route` — module-local шлях екрана, який відкрити після тапу (`"break"`, `"book/aesop"`). Без нього відкривається перший екран.
4. Обробник `context.onOpenRoute { route in … }` (у `didLaunch` або в корені) перемикає вкладку чи відкриває екран. Дані сповіщення приходять у `context.onNotificationTap`, кнопки дій — там само з `ModuleNotifier.actionKey`.
5. Перевірка в симуляторі без натискань: `-notificationTap pockethub://<id>/<route>` (з `-openModule <інший id>` — перехід з іншого застосунку). Приклади: `pocket-demo` (маршрут `about`) і `pocket-twenty` (`break`, `history`, `settings`).

## Чек-лист

- [ ] Залежить тільки від `pocket-kit` і системних фреймворків
- [ ] Імена Swift-таргетів починаються з `<Product>` (без конфліктів з іншими модулями)
- [ ] Немає `NavigationStack` у кореневому екрані (для `.hubNavigation`)
- [ ] Тексти uk/ru/en з префіксом `<id>.`; кольори семантичні (тема системна)
- [ ] Дані тільки в `context.defaults` / `context.storageDirectory`
- [ ] Дозволи перелічені в `pocket-module.json`
- [ ] Сповіщення тільки через `context.notifier`; `route` веде на потрібний екран, `onOpenRoute` його відкриває
- [ ] Поле `icon` у `pocket-module.json` збігається з `ModuleIcon` у маніфесті
- [ ] Віджети (якщо є): поле `widgets`, `entry` відповідає `AppIntentsPackage`, `kind` з префіксом id, дані в `<App Group>/Modules/<id>/`
- [ ] `make test` у репозиторії модуля і `make local` у хабі проходять
