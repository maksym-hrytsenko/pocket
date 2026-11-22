# Архітектура Pocket

## Цілі

1. Один встановлений застосунок замість багатьох (ліміт 3 застосунки на безкоштовний Apple ID).
2. Кожен застосунок — окремий проєкт: власний репозиторій, історія, документація, тести.
3. Новий застосунок підключається за кілька кроків, без правок коду хабу чи інших застосунків.
4. Спільне (навігація, мова, тема, сповіщення, налаштування) реалізоване один раз — у хабі.
5. Застосунки не знають один про одного.

## Загальна схема

```
 GitHub                          Mac: тека хабу (pocket)                         iPhone
┌───────────────┐  git fetch   ┌─────────────────────────────────────┐
│ pocket-kit     │────────────▶ │ .modules/pocket-kit                  │
│ pocket-demo    │────────────▶ │ .modules/pocket-demo  ──┐            │
│ pocket-<app>   │────────────▶ │ .modules/pocket-<app> ──┤ local SPM  │
└───────────────┘              │                        ▼ packages   │
 ../pocket-* (робочі копії) ──▶ │ tools/pocket.py generate             │
     make local: copy          │   Generated/modules.yml  (XcodeGen) │
                               │   App/Generated/ModuleRegistry.swift│
                               │ xcodegen → xcodebuild → devicectl ──┼──▶ Pocket.app
                               └─────────────────────────────────────┘
```

Залежності йдуть лише в одному напрямку:

```
Pocket (хаб) ──▶ кожен модуль ──▶ pocket-kit
      └────────────────────────▶ pocket-kit
```

Модуль не імпортує хаб і не імпортує інші модулі. Хаб звертається до модуля тільки через тип, указаний у `pocket-module.json`.

## Вибір механізму: Swift-пакети + синхронізація скриптом

Розглянуті варіанти:

| Варіант | Плюси | Мінуси |
| --- | --- | --- |
| **Git submodules** | Версії зафіксовані в хабі | Кожне тижневе оновлення — коміт у хаб; detached HEAD і забуті `submodule update`; хаб повинен знати внутрішню структуру застосунків (файли, ресурси) |
| **Remote Swift packages (URL + версія)** | Стандартний SPM, `Package.resolved` | Мої репозиторії приватні: xcodebuild тягне їх через облікові записи Xcode, а не `gh` (крихко в CLI); для «останнього коміту гілки» доводиться скидати кеш SPM; немає режиму «зібрати з незакоміченої робочої копії» |
| **Монорепо** | Одна збірка | Суперечить головній вимозі: окремі репозиторії й історія для кожного застосунку |
| **Обрано: кожен застосунок — Swift-пакет у своєму репозиторії; `tools/pocket.py` клонує або копіює їх у `.modules/` і підключає як local packages** | Окремі репозиторії; одна команда оновлення; авторизація через звичайний `git` + `gh`; той самий механізм працює і з GitHub (`make weekly`), і з робочими копіями (`make local`); Xcode бачить звичайні пакети (ресурси, локалізація, превʼю); у хабі нічого не комітиться під час оновлення | Потрібен власний скрипт (~400 рядків stdlib Python) і `apps.json` як реєстр |

Чому саме так:

- **Swift-пакет — природна межа модуля.** Пакет має власні таргети, ресурси (`Bundle.module`), локалізацію і тести. Хаб не знає, які файли всередині.
- **Local packages замість remote.** Усе, що потрібно Xcode, лежить у `.modules/`: збірка не ходить у мережу й не залежить від облікових записів Xcode. Мережа потрібна лише кроку `sync`, і він використовує той самий `git`, що й термінал.
- **`pocket-kit` підключається відносним шляхом `../pocket-kit`.** У `.modules/` kit лежить поруч із модулями, а на Mac `~/Projects/pocket-kit` лежить поруч із `~/Projects/pocket-<app>`. Тому той самий `Package.swift` працює і в хабі, і під час окремої розробки. Хаб і всі модулі бачать один примірник kit, тож конфлікту ідентичності пакетів не виникає.
- **Згенерований код замість ручної реєстрації.** Список модулів, їхні залежності й дозволи з'являються в проєкті автоматично з `apps.json` і `pocket-module.json`. Тому додавання застосунку не вимагає правок у Swift-коді хабу.

## Контракт модуля

Модуль складається з двох частин: файлу `pocket-module.json` для збірки та типу `HubModule` для роботи на телефоні.

### `pocket-module.json` (корінь репозиторію модуля)

```json
{
  "id": "demo",
  "contract": 1,
  "product": "DemoApp",
  "entry": "DemoAppModule",
  "permissions": ["notifications"]
}
```

| Поле | Зміст |
| --- | --- |
| `id` | Стабільний ідентифікатор: `[a-z][a-z0-9-]`, збігається з `id` в `apps.json`. Від нього залежать сховища модуля, тож **не змінюй його** після першого встановлення |
| `contract` | Версія контракту, під яку написано модуль. Хаб не збере модуль з іншою версією, ніж у `pocket-kit` (`CONTRACT_VERSION`) |
| `product` | Назва library-продукту (і Swift-модуля) пакета |
| `entry` | Тип, що реалізує `HubModule` |
| `icon` | Іконка застосунку для іконки хабу: `{"image": "<шлях до квадратного PNG у репозиторії>"}` (колишня іконка застосунку) або `{"symbol": "<SF Symbol>", "color": "#RRGGBB"}`. Має збігатися з `ModuleIcon` у маніфесті. Без поля — іконка шаблону (`sparkles`, індиго) |
| `permissions` | Системні дозволи: `notifications`, `camera`, `microphone`, `photos`, `photosAdd`, `location`, `contacts`, `calendar`, `reminders`, `motion`, `health`, `speech`, `faceID`, `bluetooth`. Хаб додає відповідні `NS…UsageDescription` до свого Info.plist (тексти uk/ru/en — в `App/Resources/*/InfoPlist.strings`) |
| `documentTypes` | Необов'язково: файли, які модуль відкриває (`[{"identifier": "com.example.archive", "name": "…", "extensions": ["ext"]}]`). Хаб оголошує типи у своєму Info.plist (`CFBundleDocumentTypes`, `UTExportedTypeDeclarations`), а відкритий у Pocket файл (AirDrop, «Файли», «Відкрити в…») передає модулю за розширенням через `context.onOpenFile`. Одне розширення може належати лише одному модулю |

### `HubModule` (pocket-kit)

```swift
@MainActor
public protocol HubModule {
    associatedtype RootView: View
    static var manifest: ModuleManifest { get }
    @ViewBuilder static func makeRootView(context: ModuleContext) -> RootView
    static func didLaunch(context: ModuleContext) // необов'язково: раз на запуск, до відкриття модуля
}

public struct ModuleManifest {
    var name: String                    // локалізована назва
    var summary: String                 // один рядок опису
    var icon: ModuleIcon                // картинка з бандла модуля (колишня іконка) або SF Symbol + колір
    var presentation: ModulePresentation // .hubNavigation (типово) або .fullScreen
    var settings: [ModuleSetting]       // .toggle / .stepper / .choice / .text
}
```

- **`.hubNavigation`**: хаб показує кореневий екран модуля у своєму `NavigationStack` із кнопкою «назад» і кнопкою налаштувань модуля. Модуль користується `NavigationLink` / `navigationDestination`, але власного `NavigationStack` не створює.
- **`.fullScreen`**: модуль займає весь екран (власні вкладки чи навігація) і сам викликає `context.exitToHub()`.
- **`didLaunch(context:)`** (типово порожній): хаб викликає його для кожного модуля під час кожного запуску, зокрема фонового (кнопка сповіщення, фонове оновлення). Тут реєструють `onRefresh` і `onNotificationTap`, які мають працювати без екрана модуля. Має бути швидким.

### `ModuleContext`: що хаб дає модулю

| Член | Призначення |
| --- | --- |
| `moduleID` | `id` модуля |
| `defaults` | Окремий `UserDefaults(suiteName: "pocket.module.<id>")`. Використання: `@AppStorage("key", store: context.defaults)`. Тут же лежать значення налаштувань з маніфесту (типові значення реєструє хаб) |
| `storageDirectory` | `Application Support/Modules/<id>/` для файлів і баз даних (`ensureStorageDirectory()` створює теку) |
| `notifier` | `ModuleNotifier`: ідентифікатори автоматично отримують префікс `<id>.`, у сповіщення додається мітка модуля, `cancelAll()` прибирає лише свої |
| `onNotificationTap { payload in }` | Обробник відповіді на своє сповіщення (`userInfo` зі `schedule`). Звичайний тап спершу відкриває модуль; кнопка дії (`payload[ModuleNotifier.actionKey]`) обробляється без переходу. Відповіді до встановлення обробника (холодний старт) буферизуються |
| `notifier.setCategories([...])` | Кнопки під сповіщеннями (`NotificationCategory` / `NotificationAction`, `opensApp` — чи відкривати застосунок). Категорії в iOS спільні на весь застосунок, kit об'єднує набори всіх модулів; у `schedule(category:)` передається id категорії |
| `notifier.delivered()`, `removeDelivered(ids:)` | Свої сповіщення, що ще висять у Центрі сповіщень |
| `onRefresh { }` | Робота без відкритого екрана (наприклад, доплановування ковзного вікна сповіщень). Хаб викликає її щоразу, коли Pocket стає активним, і під час фонового оновлення iOS (`BGAppRefreshTask` хабу, коли iOS вирішить) |
| `onOpenFile { url in }` | Файл із розширенням із `documentTypes`, відкритий у Pocket. Хаб спершу відкриває модуль; файли до встановлення обробника буферизуються |
| `exitToHub()`, `showSettings()` | Навігація, яку надає хаб |
| `ModuleContext.preview()` | Контекст для `#Preview` і тестів |

### Що належить хабу, а що модулю

| Хаб | Модуль |
| --- | --- |
| Список застосунків, порядок, вхід і вихід | Усі власні екрани |
| Екран налаштувань модуля (за маніфестом), скидання налаштувань | Оголошення налаштувань і реакція на них |
| Запит дозволу на сповіщення, маршрутизація тапів | Планування власних сповіщень через `notifier` |
| Мова (системний вибір iOS для застосунку), тема (системна) | Тексти uk/ru/en у своєму `Bundle.module`, семантичні кольори |
| Info.plist, підпис, іконка, встановлення | Перелік потрібних дозволів у `pocket-module.json` |
| Нагадування про перепідпис | — |

## Хаб зсередини

| Файл | Роль |
| --- | --- |
| `App/Sources/PocketApp.swift` | `@main`, делегат `UNUserNotificationCenter` (банери на передньому плані, тап → модуль) |
| `App/Sources/HubModel.swift` | Список модулів, порядок, контексти (по одному на модуль), навігація, налаштування хабу |
| `App/Sources/ModuleRegistration.swift` | Type-erased обгортка над `HubModule`: лише вона створює `AnyView` модуля |
| `App/Generated/ModuleRegistry.swift` | Генерується: `import` кожного модуля й масив `GeneratedModules.all` |
| `App/Sources/Services/SigningMonitor.swift` | Читає `ExpirationDate` з `embedded.mobileprovision`, планує нагадування, показує банер |
| `App/Sources/Views/*` | Головний список, налаштування хабу, налаштування модуля |

Ізоляція даних: кожен модуль має власний `UserDefaults`-suite, власну теку й власний префікс ідентифікаторів сповіщень. Налаштування самого хабу (`hub.*`) лежать у `UserDefaults.standard`. Ідентифікатор `pocket-hub` зарезервовано для сповіщень хабу.

Обмеження iOS, спільні для всіх модулів:
- до **64** запланованих локальних сповіщень на весь застосунок, тож модулі планують «ковзне вікно», а не місяці наперед;
- безкоштовна команда не має push-сповіщень, App Groups, HealthKit, iCloud та інших capabilities, що потребують платного акаунта.

## Генерація проєкту

`tools/pocket.py sync` пише `.modules/lock.json`: які репозиторії, гілки й коміти взято. `tools/pocket.py generate` будує з нього:

- `Generated/modules.yml` — include для `project.yml` з `packages`, залежностями таргета `Pocket` і ключами Info.plist для дозволів;
- `App/Generated/ModuleRegistry.swift` — реєстрацію модулів з інформацією про джерело. Її видно на телефоні: Налаштування модуля → «Про застосунок».

- `Generated/Icon.xcassets/AppIcon.appiconset` — іконка хабу (див. нижче).

Усе це не комітиться. `Pocket.xcodeproj` теж генерується (`make project`), тому налаштування проєкту змінюються лише в `project.yml` і `Config/*.xcconfig`.

## Іконка хабу

Іконка Pocket — папка iOS з мініатюрами іконок підключених застосунків. Її не малюють і не редагують вручну:

1. `generate` (тобто кожен `make project`, `weekly`, `local`, `build`) викликає `render_hub_icon` у `tools/pocket.py`; окремо — `make icon` (`tools/pocket.py icon --force`).
2. Список: `hubIcon.order` з `apps.json`, потім решта застосунків у порядку підключення (`apps`), не більше `hubIcon.max` (типово 9). Тому понад 9 застосунків іконка не змінюється.
3. Для кожного застосунку береться поле `icon` з його `pocket-module.json` (картинка з репозиторію або SF Symbol із кольором).
4. `tools/make-icon.swift` (CoreGraphics, без сторонніх залежностей: `tools/pocket.py` лишається на stdlib) малює непрозорий PNG 1024×1024: 1 мініатюра — велика посередині, 2 — поруч, 3–9 — сітка 3 стовпці з рядками по центру й порожніми вільними клітинками.
5. Результат — `Generated/Icon.xcassets/AppIcon.appiconset` (одне зображення 1024 px; решту розмірів Xcode виводить сам). Поруч лежить `.inputs.sha256`: якщо скрипт, список і картинки не змінилися, іконка не перемальовується.

## Підпис і нагадування

- `make device` збирає з `-allowProvisioningUpdates`: Xcode сам створює або оновлює профіль Personal Team. Після встановлення `tools/pocket.py signing` читає `ExpirationDate` з профілю і пише `build/last-install.json`.
- На телефоні `SigningMonitor` під час кожної активації застосунку читає той самий профіль із бандла і планує два сповіщення: за 24 і за 3 години до кінця. За 2 дні на головному екрані з'являється банер.
- На Mac `make reminder` ставить LaunchAgent `pocket.signing-reminder`, який двічі на день виконує `tools/pocket.py check-signing --notify` і показує сповіщення macOS, якщо до кінця лишилося менше 1,5 доби.
