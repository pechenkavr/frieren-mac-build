# FrierenVPN — Unified Design System (`DESIGN.md`)

> Канонический справочник по визуальному дизайну, токенам, типографике, анимациям, ассетам и UX-правилам всей экосистемы **FrierenVPN**:
> - **Приложение** `FrierenVPN App` (`frieren_app`) — Android, Windows, Linux, macOS (Flutter)
> - **Основной сайт** `site.frieren.lol` (`frieren_main_site`)
> - **Портал загрузок** `download.frieren.lol` (`frieren_app_site`)
> - **Админ-панель** `adm-panel.frieren.lol` (`adm_panel_frieren`)

Если контекст разговора потерян — начинай любую UI-задачу с этого файла и указанных ниже файлов-источников.

---

## 1. Визуальная философия

**«Monochrome Obsidian OLED & Champagne Titanium»**

- **Чистый OLED-чёрный фон** (`#000000`) и **резкий белый** (`#FFFFFF`) как главный акцент.
- **Тонкие архитектурные рамки** (`#2B2B2B` или `rgba(255,255,255,0.22)`), без жирных теней и без «glassmorphism-мыла».
- **Никакого дешёвого неона, фиолетово-синих градиентов и AI-слопа.** Цвет используется **хирургически**, только как семантический сигнал:
  - **Champagne Titanium** (`#D6C7B2`) — подключение, ожидание, staff/special.
  - **Sage Emerald** (`#47C983`) — **только** для крошечных индикаторов (`6–6.5px` live-точка) и позитивных статусов (`OK`, `active`, `готово`).
  - **Swiss Crimson** (`#E53945`) — ошибки (Mimic error), опасные действия, непрочитанные бейджи.
  - **Amber** (`#F2B749`) — предупреждения / частичные статусы (только в main site / admin).
- **Все сайты и апка выглядят как один продукт**: единый космический фон (`CosmicManaStage` / `cosmic-engine.js`), общий `app_icon.jpg`, общие шрифты, кривые анимаций и радиусы.
- **Только одна тема — тёмная OLED.** Светлая тема намеренно не используется.

---

## 2. Цветовые токены (Flutter ↔ Web CSS)

| Назначение | Flutter (`FrierenThemeTokens` / `FrierenTheme`) | `site.frieren.lol` & `download.frieren.lol` | `adm-panel.frieren.lol` |
|---|---|---|---|
| Фон экрана (void) | `#000000` (`scaffoldBg`) | `--bg-void: #000000` | `--bg-void: #000000` |
| Бар / шапка / rail | `#060606` (`barBg`) | `--bg-bar: rgba(6,6,6,0.86)` / `0.82` | `--bg-rail: #070709` |
| Карточка (surface) | `#0D0D0D` (`cardBg`) | `--bg-surface: #0d0d0d` | `--bg-surface: #0e0e11` |
| Вложенная поверхность | `#141414` (`subtleSurface`) | `--bg-subtle: #141414` | `--bg-subtle: #15151a` |
| Приподнятый элемент | `#101010` (popup/menu) | `--bg-elevated: #181818` / `#171717` | `--bg-elevated: #1c1c22` |
| Тонкая рамка (hairline) | `#2B2B2B` (`cardBorder`) | `--border-hairline: #2b2b2b` | `--border-hairline: #25252d` |
| Яркая рамка карточек/попапов | `Colors.white` @ `0.22–0.26` | `--border-bright: rgba(255,255,255,0.22)` | `--border-bright: rgba(255,255,255,0.22)` |
| Рамка фокуса | `#FFFFFF` (`width: 1.4`) | `--border-focus: rgba(255,255,255,0.56)` | — |
| Основной текст | `#FFFFFF` (`fgPrimary`) | `--fg-primary: #ffffff` | `--fg-primary: #ffffff` |
| Вторичный текст | `#C8C8C8` (`fgSecondary`) | `--fg-secondary: #c8c8c8` | `--fg-secondary: #b9b9c3` |
| Приглушённый текст | `#949494` (`mutedText`) | `--fg-muted: #949494` | `--fg-muted: #7c7c88` |
| Champagne (connecting/staff) | `#D6C7B2` (`staffGold`) | `--accent-staff: #d6c7b2` | `--accent-staff: #d6c7b2` |
| Primary / Connected shield | `#FFFFFF` (`manaViolet` / `shieldTeal`) | `#ffffff` | `#ffffff` |
| Live LED / Active | `#47C983` (`livePulse`) | `--accent-live: #47c983` | `--accent-live: #47c983` |
| Warning / Partial | — | `--accent-amber: #f2b749` | `--accent-amber: #f2b749` |
| Error / Crimson | `#E53945` (`mimicCrimson` / `rubyGem`) | `--accent-crimson: #e53945` | `--accent-crimson: #e53945` |
| Hero-градиент | `[#0E0E0E, #000000]` | Чистый `#000000` + звёзды/планета | `radial-gradient` champagne 6% сверху справа |

> **Примечание:** В `FrierenThemeTokens` исторические имена `manaViolet` и `shieldTeal` оба намеренно равны `#FFFFFF` — не менять их обратно на фиолетовый/бирюзовый!

---

## 3. Типографика

### Web (все 3 сайта — локальные `.woff2`, без внешних CDN!)
- **Display / заголовки / бренд:** `"Unbounded", system-ui, -apple-system, sans-serif`
- **Основной текст / UI:** `"Onest", system-ui, -apple-system, sans-serif`
- **Код, пинги, ID, версии, суммы, токены:** `"JetBrains Mono", ui-monospace, SFMono-Regular, monospace` + `font-variant-numeric: tabular-nums`
- Базовый размер: `16px` (`site`, `download`), `15px` (`adm-panel`), `line-height: 1.5`.
- Антиалиасинг: `-webkit-font-smoothing: antialiased`.
- Выделение текста: белый фон `#FFFFFF`, чёрный текст `#000000`.

### Flutter (`FrierenVPN App`)
- AppBar title: `16.5px`, `w800`, `letterSpacing: -0.3`.
- Dialog title: `15.5px`, `w700`, `letterSpacing: -0.2`.
- Body / Dialog / Popup / Button: `13px`, `w500–w700` (FilledButton `w700`, OutlinedButton `w600`).
- Подписи / чипы / сегменты / тултипы: `11–12.5px`.
- Все числовые значения (пинги, порты, HWID, скорости, трафик) — `monospace` / `tabularFigures`, чтобы не дёргалась ширина.

---

## 4. Система движения (`FrierenMotion` ↔ CSS)

Плавное, «неспешное», физическое движение на **60/120fps** без резких рывков. Обязательно поддерживается `Reduced Motion` (`MediaQuery.disableAnimationsOf(context)` / `prefers-reduced-motion`).

| Токен | Кривая / значение | Назначение |
|---|---|---|
| `easeOutCrisp` / `--ease-out-crisp` | `cubic-bezier(0.22, 1.0, 0.36, 1.0)` | Основной UI: кнопки, карточки, дропдауны, появление |
| `easeOutExpo` / `--ease-out-expo` | `cubic-bezier(0.19, 1.0, 0.22, 1.0)` | Кинематографичные фокусы, hero, модалки |
| `easeInOutMorph` / `--ease-in-out-morph` | `cubic-bezier(0.45, 0.0, 0.15, 1.0)` | Переключение вкладок, док, морфы |
| `easeOutExit` / `--ease-out-exit` | `cubic-bezier(0.33, 1.0, 0.68, 1.0)` | Плавное исчезновение |
| `snappySpring` | `mass: 1.0, stiffness: 320, damping: 28` | Тактильные нажатия (`MotionPressScale`) |
| `gentleSpring` | `mass: 1.0, stiffness: 200, damping: 24` | Мягкое успокоение hero-элементов |
| `micro` / `--dur-micro` | `140ms` | Press/hover, микро-отклик |
| `fast` / `--dur-fast` | `240–280ms` | Табы, тултипы, меню |
| `standard` / `--dur-standard` | `400–420ms` | Карточки, экраны, переходы |
| `morph` / `--dur-morph` | `540ms` | Сложные переходы между состояниями |
| `orbital` | `5200ms` | Фоновое орбитальное вращение |

---

## 5. Компоненты, радиусы и интеракции

| Элемент | Flutter | Web |
|---|---|---|
| Карточки | `radius: 14`, `#0D0D0D`, border `white@0.22`, `elevation: 0` | `--radius-card: 16px` (`14px` в админке), `#0d0d0d`, `border-hairline` |
| Внутренние блоки / поля / кнопки | `radius: 10–12`, `minHeight: 36–38` | `--radius-inner: 12px` (`10px` в админке) |
| Пилюли / бейджи / CTA | `Stadium` / `999px` | `--radius-pill: 999px` |
| Primary Button | Белый фон `#FFFFFF`, чёрный текст `#000000`, `w700` | Белый фон, чёрный текст |
| Secondary / Outlined | `rgba(13,13,13,0.8)`, border `white@0.24`, белый текст | Тёмный фон, тонкая светлая рамка |
| Switch | Выкл: `#141414` + `#949494` кружок; Вкл: `#FFFFFF` трек + `#000000` кружок (без обводки) | — |
| Popup / Dropdown Menu | `#101010`, `radius: 14`, border `white@0.26`, `padding: 6px` | Тёмный popover, `border-bright` |
| Bottom Sheet | `#0D0D0D`, `top radius: 16`, border `white@0.22` | Мобильная шторка / centered modal |
| SnackBar / Toast | Floating, `#141414`, `radius: 12`, border `white@0.22` | Toast stack в углу (auto-hide ~4.2с) |
| Focus Ring | `focusColor: transparent` на меню (без жёлтых/синих вспышек) | `:focus-visible { outline: 2px solid #fff; outline-offset: 3px; }` |
| Scrollbar | Системный тёмный | `8px`, thumb `#2b2b2b`, track `#000` |

---

## 6. Фирменная визуальная сцена, анимации и маскоты

### Общие виджеты `FrierenVPN App`
- **`CosmicManaStage`** (`cosmic_backdrop.dart`) — звёздное небо + кешированный горизонт планеты (на вебе порт — `cosmic-engine.js` -> `FrierenMotionStage`).
- **`LaunchStarburstOverlay`** (`main.dart`) — стартовая вспышка/варп-звёзды при запуске с иконкой `app_icon.jpg`.
- **`ManaShieldReactor`** (`motion_primitives.dart`) — центральный реактор/кнопка подключения (состояния `disconnected`, `connecting`, `connected`, `error`; на главном сайте порт в hero).
- **`FrierenMascotHero`** (`frieren_mascot_card.dart`) — маскот с космической аурой и левитацией при `connecting`/`disconnecting`.
- **`SolairScrubberDock`** (`motion_primitives.dart`) — нижняя навигационная панель с делениями-рисками (`maxWidth: 660` на широких экранах `>= 780px`).
- **`MotionPressScale`**, **`MotionSegmentedBar`**, **`ChoreographedSlideIn`**, **`SpotlightPerspectiveCard`**, **`KineticRollText`**, **`RadialTelemetryRing`**, **`FrierenMenuItem`** (`motion_primitives.dart`).
- **`LiveRoutePipeline`**, **`CosmicTrafficWave`** (`cosmic_backdrop.dart`) — визуализация маршрута и живых графиков трафика.
- **`CountryFlagIcon`** (`country_flag.dart`) — **векторные** флаги стран (никаких 2-буквенных текстовых заглушек!).
- **`TopProcessBanner`** (`process_banner.dart`) — верхний баннер фоновых процессов (обновление подписки, geo-баз, пинг, подключение).

### Маппинг спрайтов `app/assets/sprites/`
| Состояние VPN | Файл спрайта |
|---|---|
| `connected` (по умолчанию) | `frieren_connected_staff.png` |
| `connected` (альтернативная поза) | `frieren_connected_throne.png` |
| `connecting` / `disconnecting` | `frieren_chibi_smol.jpg` |
| `error` (Mimic!) | `frieren_mimic_error.png` |
| `disconnected` (есть серверы) | `frieren_idle.png` |
| `disconnected` (нет серверов) | `frieren_sleep.png` |

Иконка приложения (единая на апке, `site.frieren.lol`, `download.frieren.lol`, `adm-panel.frieren.lol`):
- `app/assets/icons/app_icon.jpg` (и `app_icon.ico` для Windows tray).

---

## 7. Адаптивность и UX-особенности по проектам

### 1. `FrierenVPN App` (`frieren_app`)
- Точка перелома: **`width >= 780px`** (desktop) vs **`< 780px`** (mobile).
- На широком экране `SolairScrubberDock` центрируется с `maxWidth: 660`.
- **Android**: Quick Settings tile (`FrierenTileService`) — тап включает/выключает VPN, **долгое нажатие открывает приложение** (`QS_TILE_PREFERENCES`).
- **Windows**: иконка в трее с контекстным меню выбора серверов и быстрого подключения (`tray_manager`).
- **Экраны:** Главная (`home_screen`), Подписки (`subscriptions_screen`), Маршрутизация / Per-App (`routing_screen`), Диагностика: Статистика + Логи (`diagnostics_screen`), Настройки (`settings_screen`), О приложении (`about_screen`), QR-сканер (`qr_scanner_screen`).
- **Языки:** RU / EN через `FrierenLocaleScope` + `AppStrings`.
- **В настройках не показывать пользователю внутренние инженерные кнопки** (например, ручное обновление Xray-ядра и списки лицензий).

### 2. Основной сайт `site.frieren.lol` (`frieren_main_site`)
- **Максимальная ширина контейнера:** `1180px`.
- **Шапка:** логотип + `app_icon.jpg`, навигация (`Тарифы`, `FrierenApp`, FAQ), иконка **Поддержки** (наушники) рядом с колокольчиком уведомлений, переключатель языка (на мобильном — **компактная кнопка в 1 тап** `#langMobileBtn`, чтобы освободить место под значок поддержки!), кнопка кабинета.
- **Скрытие пустого бейджа:** `.notif-badge[hidden] { display: none !important; }`.
- **Тексты строго маркетинговые и понятные обычному пользователю** — никаких упоминаний протоколов (`VLESS`, `Reality`, `Hysteria2`, расширений конфигов) в пользовательском копирайте! Говорить языком выгод: низкий пинг, YouTube в 4K, обходит глушилки, 7 ГБ/мес White бесплатно и т.д.
- **Юридические страницы:** отдельные полноценные страницы `/terms` (`public/terms.html`) и `/privacy` (`public/privacy.html`) в едином дизайне с 2-колоночной мобильной шапкой (`legal-nav-actions`) — **не** кривые модальные окна!
- **FAQ:** плавные шевроны-стрелочки, поворачивающиеся при раскрытии.
- **Мобильные карусели:** по 1 карточке на экран, стрелки + свайп.

### 3. Портал загрузок `download.frieren.lol` (`frieren_app_site`)
- **Тот же** дизайн-язык, `cosmic-engine.js`, `Unbounded` + `Onest` + `JetBrains Mono`, `max-width: 1180px`.
- В шапке слева от `RU|EN` — кнопка поддержки (на мобильном — `#langMobileBtn` в 1 тап).
- Проксирует `/api/support/*` на `site.frieren.lol` (единая система тикетов!).
- Живой манифест версий берётся из `/updates/versions.json` (отдаётся Nginx с локального кеша Молдовы `/var/cache/frieren-updates/versions.json`).
- **Важно:** позиционировать `FrierenVPN App` как **открытый клиент для любых подписок** (не только FrierenVPN).

### 4. Админ-панель `adm-panel.frieren.lol` (`adm_panel_frieren`)
- **Утилитарный тёмный OLED-инструмент** (`--bg-surface: #0e0e11`, `--radius-card: 14px`, `--border-hairline: #25252d`).
- **Desktop:** фиксированный sidebar + topbar с `Ctrl+K` быстрым поиском клиентов.
- **Mobile:** нижний `mobile-tabbar` (с красным бейджем непрочитанных тикетов поддержки) + карточный вид вместо широких таблиц.
- **Производительность:** JS-модули (`views-main`, `views-ops`, `views-support`, `wire-extra`, `drawer`) подгружаются лениво через `import()`, чтобы первый экран грузился мгновенно (`< 13 KB` gzip).
- **Безопасность:** без назойливого бана по IP при входе/поиске; доступ по личным ключам (`Alex` / `Stepan`) + полный audit log.
- **На Дашборде:** 4 KPI-карточки, блок **«Скачивания FrierenVPN App»** (сессии, завершено, уникальные, сегодня, 7 дн., трафик, по ОС, 14-дневный график, по версиям, последние скачивания со статусом `готово`/`обрыв`), здоровье сервисов и быстрые операции.

---

## 8. Правила «не сломать» (Checklist для любой правки)

1. Не добавлять дешёвые синие/фиолетовые градиенты, свечения или светлую тему.
2. Сохранять `#000000` фон, `#0D0D0D`/`#0E0E11` карточки, `#D6C7B2` champagne и `#47C983` **только** для мелких live-точек/статусов.
3. Не заменять `CountryFlagIcon` текстом/эмодзи и не ломать состояния `FrierenMascotHero`.
4. Не использовать внешние Google Fonts CDN на сайтах — шрифты лежат локально в `assets/fonts/*.woff2`.
5. Всегда учитывать `Reduced Motion` при добавлении новых анимаций.
6. Для всех числовых метрик (пинг, трафик, цены, счётчики, ID) использовать `monospace` / `tabular-nums`.
7. Проверять мобильный вьюпорт (`360–412px`) при правках шапки, модалок, карточек и таблиц — не допускать горизонтального скролла (`overflow-x: clip`) и сплюснутых иконок.
8. На `site.frieren.lol` не возвращать технический жаргон (протоколы/порты) в маркетинговые тексты.
9. В `adm_panel_frieren` при изменении JS-модулей обновлять query-параметр кеш-баста (`?v=YYYYMMDDx`) в `admin.js`.

---

## 9. Файлы-источники истины

- **Flutter тема:** [`frieren_app/app/lib/app/theme/frieren_theme.dart`](frieren_app/app/lib/app/theme/frieren_theme.dart)
- **Flutter анимации:** [`frieren_app/app/lib/app/theme/frieren_motion.dart`](frieren_app/app/lib/app/theme/frieren_motion.dart)
- **Flutter примитивы и док:** [`frieren_app/app/lib/app/widgets/motion_primitives.dart`](frieren_app/app/lib/app/widgets/motion_primitives.dart)
- **Flutter космос/трафик/маршрут:** [`frieren_app/app/lib/app/widgets/cosmic_backdrop.dart`](frieren_app/app/lib/app/widgets/cosmic_backdrop.dart)
- **Flutter маскот:** [`frieren_app/app/lib/features/home/widgets/frieren_mascot_card.dart`](frieren_app/app/lib/features/home/widgets/frieren_mascot_card.dart)
- **Основной сайт CSS:** [`frieren_main_site/public/css/styles.css`](frieren_main_site/public/css/styles.css)
- **Портал загрузок CSS:** [`frieren_app_site/css/styles.css`](frieren_app_site/css/styles.css)
- **Админ-панель CSS:** [`adm_panel_frieren/public/css/admin.css`](adm_panel_frieren/public/css/admin.css)
