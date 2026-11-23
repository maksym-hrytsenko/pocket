# CLAUDE.md

Правила розробки модуля **__DISPLAY_NAME__** для хабу Pocket.

- Це окремий застосунок в окремому репозиторії. У хаб він потрапляє **лише** через контракт `HubModule` з `pocket-kit` і файл `pocket-module.json`.
- Залежності: тільки `pocket-kit` (шлях `../pocket-kit`) і системні фреймворки. **Ніколи** не залежи від інших модулів Pocket і не імпортуй код хабу.
- Код, імена й коментарі англійською; тексти інтерфейсу — тільки в `Resources/{uk,ru,en}.lproj/Localizable.strings` з префіксом `__MODULE_ID__.`, через `bundle: .module`.
- Дані зберігай тільки в `context.defaults` (`@AppStorage(..., store: context.defaults)`) і `context.storageDirectory`. Сповіщення — тільки через `context.notifier.schedule(…, route:)`: назву застосунку, іконку, групування й посилання додає хаб, тож у `title` назву не дублюй; екран за маршрутом відкривай у `context.onOpenRoute`.
- Не створюй `NavigationStack` у кореневому екрані: його дає хаб (для `presentation: .hubNavigation`).
- Тема системна: використовуй семантичні кольори (`.primary`, `.secondary`, `Color(.systemBackground)`), не задавай `preferredColorScheme`.
- Імена Swift-таргетів починай з `__PRODUCT__`, щоб не конфліктувати з іншими модулями в хабі.
- Новий системний дозвіл → додай його в `permissions` у `pocket-module.json` (список значень — `ModulePermission` у pocket-kit).
- Перед комітом: `make test` (тести на iOS Simulator); якщо змінювався інтерфейс — `make local` у хабі й перевірка на телефоні.
