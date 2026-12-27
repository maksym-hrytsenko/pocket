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
| `permissions` | Системні дозволи: `notifications`, `camera`, `microphone`, `photos`, `photosAdd`, `location`, `contacts`, `calendar`, `reminders`, `motion`, `health`, `speech`, `faceID`, `bluetooth`, `localNetwork`, `mediaLibrary`. Хаб додає відповідні `NS…UsageDescription` до свого Info.plist (тексти uk/ru/en — в `App/Resources/*/InfoPlist.strings`) |
| `widgets` | Необов'язково: віджети модуля, `{"product": "<library>", "entry": "<тип>"}`. Хаб збирає з них своє розширення `PocketWidgets` (див. [Віджети](#віджети)) |
| `intents` | Необов'язково: публічний тип `AppIntentsPackage` з продукту модуля. Хаб реєструє через нього дії для Siri та Команд |
| `backgroundModes` | Необов'язково: фонові режими iOS, поки лише `["audio"]` (звук і мікрофон далі працюють, коли Pocket згорнуто). Хаб додає їх до `UIBackgroundModes` поруч із власним `fetch` |
| `appShortcuts` | Необов'язково: шлях до файлу в репозиторії модуля (поза `Sources`) з виразами `AppShortcut(...)` — готовими фразами Siri. iOS читає фрази лише із самого застосунку, тож хаб вставляє їх у згенерований `PocketAppShortcuts`. Типи дій мають бути `public`; на всі модулі разом — не більше 10 фраз-дій. Після перейменувань модуль надсилає `Notification.Name("PocketAppShortcutsChanged")`, і хаб оновлює параметри фраз |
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
- **`didLaunch(context:)`** (типово порожній): хаб викликає його для кожного модуля під час кожного запуску, зокрема фонового (кнопка сповіщення, фонове оновлення). Тут реєструють `onRefresh`, `onNotificationTap` і `onOpenRoute`, які мають працювати без екрана модуля. Має бути швидким.

### `ModuleContext`: що хаб дає модулю

| Член | Призначення |
| --- | --- |
| `moduleID` | `id` модуля |
| `moduleName` | Локалізована назва з маніфесту (її ж хаб ставить у сповіщення) |
| `defaults` | Окремий `UserDefaults(suiteName: "pocket.module.<id>")`. Використання: `@AppStorage("key", store: context.defaults)`. Тут же лежать значення налаштувань з маніфесту (типові значення реєструє хаб) |
| `storageDirectory` | `Application Support/Modules/<id>/` для файлів і баз даних (`ensureStorageDirectory()` створює теку) |
| `notifier` | `ModuleNotifier`: єдиний спосіб надіслати сповіщення (див. [Сповіщення](#сповіщення)). `schedule(id:title:body:trigger:route:userInfo:category:)`; ідентифікатори автоматично отримують префікс `<id>.`, `cancelAll()` прибирає лише свої |
| `onNotificationTap { payload in }` | Обробник відповіді на своє сповіщення (`userInfo` зі `schedule`). Звичайний тап спершу відкриває модуль; кнопка дії (`payload[ModuleNotifier.actionKey]`) обробляється без переходу. Відповіді до встановлення обробника (холодний старт) буферизуються |
| `onOpenRoute { route in }` | Глибоке посилання в модуль: `route` натиснутого сповіщення або URL `pockethub://<id>/<route>`. Хаб уже відкрив модуль; модуль показує потрібний екран (`""` — перший екран). Під час тапу викликається після `onNotificationTap`. До встановлення обробника зберігається останній маршрут |
| `link(to: route)` | URL `pockethub://<id>/<route>` на екран модуля (для «Поділитися», Shortcuts) |
| `notifier.setCategories([...])` | Кнопки під сповіщеннями (`NotificationCategory` / `NotificationAction`, `opensApp` — чи відкривати застосунок). Категорії в iOS спільні на весь застосунок, kit об'єднує набори всіх модулів; у `schedule(category:)` передається id категорії |
| `notifier.delivered()`, `removeDelivered(ids:)` | Свої сповіщення, що ще висять у Центрі сповіщень |
| `onRefresh { }` | Робота без відкритого екрана (наприклад, доплановування ковзного вікна сповіщень). Хаб викликає її щоразу, коли Pocket стає активним, і під час фонового оновлення iOS (`BGAppRefreshTask` хабу, коли iOS вирішить) |
| `onOpenFile { url in }` | Файл із розширенням із `documentTypes`, відкритий у Pocket. Хаб спершу відкриває модуль; файли до встановлення обробника буферизуються |
| `measures` | Спільні денні величини (`SharedMeasure`, зараз `.waterML` — вода в мл). Модуль пише лише свою частку (`setOwn(_:for:day:)`, день — `SharedMeasure.dayKey`), читає суму інших (`others(_:day:)`) і дізнається про їхні зміни через `onOthersChange`. Тож відмічене у двох застосунках не рахується двічі. Хаб тримає одне сховище для всіх модулів (`hub.sharedMeasures` в `UserDefaults.standard`, 90 днів); в окремому застосунку сховище власне, і там видно лише себе |
| `exitToHub()`, `showSettings()` | Навігація, яку надає хаб |
| `ModuleContext.preview()` | Контекст для `#Preview` і тестів |

### Що належить хабу, а що модулю

| Хаб | Модуль |
| --- | --- |
| Список застосунків, порядок, вхід і вихід | Усі власні екрани |
| Екран налаштувань модуля (за маніфестом), скидання налаштувань | Оголошення налаштувань і реакція на них |
| Вигляд сповіщень (назва, іконка, групування), маршрутизація тапів і посилань `pockethub://` | Планування власних сповіщень через `notifier`, маршрути (`route`) і їхня обробка в `onOpenRoute` |
| Мова (системний вибір iOS для застосунку), тема (системна) | Тексти uk/ru/en у своєму `Bundle.module`, семантичні кольори |
| Info.plist, підпис, іконка, встановлення | Перелік потрібних дозволів у `pocket-module.json` |
| Нагадування про перепідпис | — |

## Хаб зсередини

| Файл | Роль |
| --- | --- |
| `App/Sources/PocketApp.swift` | `@main`, делегат `UNUserNotificationCenter` (банери на передньому плані, тап → модуль), `onOpenURL` (посилання `pockethub://` і файли) |
| `App/Sources/HubModel.swift` | Список модулів, порядок, контексти (по одному на модуль), навігація, налаштування хабу |
| `App/Sources/ModuleRegistration.swift` | Type-erased обгортка над `HubModule`: лише вона створює `AnyView` модуля |
| `App/Generated/ModuleRegistry.swift` | Генерується: `import` кожного модуля й масив `GeneratedModules.all` |
| `App/Sources/Services/NotificationIcons.swift` | Під час кожного запуску рендерить іконку кожного модуля в `Caches/NotificationIcons/<id>.png` для вкладення в сповіщення |
| `App/Sources/Services/SigningMonitor.swift` | Читає `ExpirationDate` з `embedded.mobileprovision`, планує нагадування, показує банер |
| `App/Sources/Views/*` | Головний список, налаштування хабу, налаштування модуля |

Ізоляція даних: кожен модуль має власний `UserDefaults`-suite, власну теку й власний префікс ідентифікаторів сповіщень. Налаштування самого хабу (`hub.*`) лежать у `UserDefaults.standard`. Ідентифікатор `pocket-hub` зарезервовано для сповіщень хабу.

## Сповіщення

Модуль надсилає сповіщення тільки через `context.notifier`. Формат однаковий для всіх, і модулі його не збирають самі: це робить `ModuleNotifier` у pocket-kit з тим, що дав хаб (назва модуля, файл іконки).

```swift
try await context.notifier.schedule(
    id: "break-1030",                 // локальний id, стане "twenty.break-1030"
    title: "Час дати очам відпочити", // що сталося: стає підзаголовком
    body: "Подивись на 6 м протягом 20 с",
    trigger: .calendar(components, repeats: false),
    route: "break",                   // екран, який відкрити (необов'язково)
    userInfo: ["kind": "eyeBreak"],   // дані для onNotificationTap (необов'язково)
    category: "break"                 // кнопки дій (необов'язково)
)
```

| Що бачить користувач | Звідки |
| --- | --- |
| **Заголовок** — назва застосунку (`manifest.name`), **підзаголовок** — `title` модуля | `ModuleNotifier.makeContent`. Якщо `title` порожній або дорівнює назві, підзаголовка немає |
| **Мініатюра праворуч** — іконка застосунку | Вкладення (`UNNotificationAttachment`) з PNG, який рендерить `NotificationIcons`. Якщо файла ще немає, сповіщення йде без мініатюри |
| **Група** в Центрі сповіщень — одна на застосунок | `threadIdentifier` = id модуля (параметр `thread` застарів і ігнорується) |
| **Тап** відкриває застосунок і потрібний екран | `userInfo` містить `pocket.module` і `pocket.link` (`pockethub://<id>/<route>`). Хаб закриває поточний модуль (якщо відкритий інший), відкриває потрібний, передає `userInfo` в `onNotificationTap`, а маршрут — в `onOpenRoute`. Працює й на холодному старті: делегат ставиться в `didFinishLaunching`, а відповіді й маршрути буферизуються до появи обробників |

**Обмеження iOS.** Іконку й назву в шапці сповіщення («POCKET» з іконкою хабу) iOS бере з бандла застосунку, і змінити їх для окремого сповіщення не можна. Єдиний системний спосіб показати замість неї іншу картинку — Communication Notifications (`INSendMessageIntent` з аватаром відправника). Він потребує відповідної capability і призначений для повідомлень від людей, тож для хабу не підходить. Тому застосунок позначено назвою в заголовку, мініатюрою-вкладенням і окремою групою. У Налаштуваннях iOS усі сповіщення хабу — один застосунок Pocket: вимкнути сповіщення одного модуля можна лише в ньому самому.

Посилання `pockethub://<id>/<route>` відкриваються й поза сповіщеннями (Safari, Shortcuts): схема зареєстрована в `project.yml`. (`pocket://` не використовуємо: її займає інший застосунок.) Для перевірки в симуляторі є DEBUG-аргументи запуску: `-openLink <url>` і `-notificationTap <url>` (той самий шлях, що й тап). Разом з `-openModule <id>` перехід відбувається через 2 с поверх уже відкритого модуля.

Обмеження iOS, спільні для всіх модулів:
- до **64** запланованих локальних сповіщень на весь застосунок, тож модулі планують «ковзне вікно», а не місяці наперед;
- безкоштовна команда не має push-сповіщень, HealthKit, iCloud та інших capabilities, що потребують платного акаунта. App Groups працюють (перевірено в Unreel і в самому хабі).

## Віджети

Розширення (widget extension) не може жити в Swift-пакеті модуля: це окремий таргет застосунку-хазяїна з власним bundle ID, Info.plist і підписом. Тому віджети всіх модулів збирає хаб в одне розширення:

1. Модуль оголошує в `pocket-module.json` поле `widgets`: library-продукт пакета і тип `entry` з `@WidgetBundleBuilder static var widgets: some Widget`, який також відповідає `AppIntentsPackage` (інтенти інтерактивних кнопок з пакета реєструються через нього).
2. `tools/pocket.py generate` (`add_widget_extension`) пише `Generated/Widgets/PocketWidgets.swift` (`@main WidgetBundle` з `<Product>.<Entry>.widgets` кожного модуля й `AppIntentsPackage` хабу), додає таргет `PocketWidgets` у `Generated/modules.yml` і вбудовує його в Pocket. Без модулів з віджетами розширення не створюється.
3. Дані: хаб і розширення мають App Group `$(POCKET_APP_GROUP)` = `group.<префікс>.pocket` (`Config/App.xcconfig`, розширення — `Config/Widgets.xcconfig`). Обидва Info.plist містять `PocketAppGroup` і `PocketLinkScheme` (`pockethub`). Модуль кладе дані для віджетів у `<App Group>/Modules/<id>/` і сам знаходить цю теку за ключем `PocketAppGroup`; `context.defaults` і `storageDirectory` розширенню недоступні.
4. Посилання з віджета — `pockethub://<id>/<route>`, їх маршрутизує хаб, як і будь-які інші.
5. `kind` віджетів має префікс id модуля (`tally.today`), щоб не збігатися між модулями.

Ліміти безкоштовного Apple ID: розширення не займає окремого місця з трьох, але має власний App ID (`<префікс>.pocket.widgets`), тож перше встановлення з віджетами реєструє ще 1–2 ідентифікатори (ліміт 10 за 7 днів). Перший модуль з віджетами — Tally. Кнопки Tally виконуються в самому розширенні й пишуть у спільну базу. Кнопки Glow виконуються в процесі застосунку (`LiveActivityIntent`), бо там є дозвіл на локальну мережу; тому `intents`-пакет Glow включає і пакет віджетів, щоб застосунок знав ці дії.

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
4. `tools/make-icon.swift` (CoreGraphics, без сторонніх залежностей: `tools/pocket.py` лишається на stdlib) малює непрозорий PNG 1024×1024 так, як iOS малює папку: фіксована сітка 3×3, клітинки заповнюються зліва направо й згори вниз, вільні лишаються порожніми. Тож 1–3 застосунки займають верхній рядок, 4–6 — два верхні, а низ папки вільний. Пропорції заміряні на справжній папці iOS 26 (192 px): поле 29, мініатюра 39, проміжок ≈ 8,5; повна сітка 3×3 стоїть по центру.
5. Результат — `Generated/Icon.xcassets/AppIcon.appiconset` (одне зображення 1024 px; решту розмірів Xcode виводить сам). Поруч лежить `.inputs.sha256`: якщо скрипт, список і картинки не змінилися, іконка не перемальовується.

## Підпис і нагадування

- `make device` збирає з `-allowProvisioningUpdates`: Xcode сам створює або оновлює профіль Personal Team. Xcode бере закешований профіль, доки той не спливе, тому перед збіркою `tools/pocket.py renew-profiles` переносить профілі `<префікс>.pocket*`, у яких лишилося менше 6 днів, у `~/Library/Developer/Xcode/UserData/Provisioning Profiles (old Pocket)`. Тоді Xcode отримує новий профіль, і кожне встановлення дає повні 7 днів. Після встановлення `tools/pocket.py signing` читає `ExpirationDate` з профілю і пише `build/last-install.json`.
- На телефоні `SigningMonitor` під час кожної активації застосунку читає той самий профіль із бандла і планує два сповіщення: за 24 і за 3 години до кінця. За 2 дні на головному екрані з'являється банер.
- На Mac `make reminder` ставить LaunchAgent `pocket.signing-reminder`, який двічі на день виконує `tools/pocket.py check-signing --notify` і показує сповіщення macOS, якщо до кінця лишилося менше 1,5 доби.
