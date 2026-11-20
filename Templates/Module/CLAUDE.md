# CLAUDE.md

Правила розробки модуля **__DISPLAY_NAME__** для хабу Вулик.

- Це окремий застосунок в окремому репозиторії. У хаб він потрапляє **лише** через контракт `HubModule` з `vulyk-kit` і файл `vulyk-module.json`.
- Залежності: тільки `vulyk-kit` (шлях `../vulyk-kit`) і системні фреймворки. **Ніколи** не залежи від інших модулів Вулика і не імпортуй код хабу.
- Код, імена й коментарі англійською; тексти інтерфейсу — тільки в `Resources/{uk,ru,en}.lproj/Localizable.strings` з префіксом `__MODULE_ID__.`, через `bundle: .module`.
- Дані зберігай тільки в `context.defaults` (`@AppStorage(..., store: context.defaults)`) і `context.storageDirectory`. Сповіщення — тільки через `context.notifier`.
- Не створюй `NavigationStack` у кореневому екрані: його дає хаб (для `presentation: .hubNavigation`).
- Тема системна: використовуй семантичні кольори (`.primary`, `.secondary`, `Color(.systemBackground)`), не задавай `preferredColorScheme`.
- Імена Swift-таргетів починай з `__PRODUCT__`, щоб не конфліктувати з іншими модулями в хабі.
- Новий системний дозвіл → додай його в `permissions` у `vulyk-module.json` (список значень — `ModulePermission` у vulyk-kit).
- Перед комітом: `make test` (тести на iOS Simulator); якщо змінювався інтерфейс — `make local` у хабі й перевірка на телефоні.
