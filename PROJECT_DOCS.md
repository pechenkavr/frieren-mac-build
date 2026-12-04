# FrierenVPN — Полная документация проекта (Architecture & Handoff Guide)

Этот документ описывает устройство монорепозитория **FrierenVPN** (`frieren_app/`), контракты между Flutter UI и Go-ядром Xray, схему БД, реализованные функции и список шагов для продолжения работы (включая сборку и отладку **Android**). Документ можно передавать в новую сессию как исчерпывающий контекст по проекту.

---

## 1. Обзор и технологический стек

**FrierenVPN** — кроссплатформенный VPN/Xray-клиент (Windows и Android) в тематике *Frieren: Beyond Journey's End* с поддержкой импорта подписок и ссылок форматов **Happ** (`vless`, `vmess`, `trojan`, `ss`, `hy2`, `socks`, raw Xray JSON, `frierenvpn://`, `happ://`).

| Слой | Технологии | Расположение |
| :--- | :--- | :--- |
| **UI & состояние** | Flutter (Dart `>=3.4.0`), `flutter_riverpod ^2.6.1`, `sqflite` / `sqflite_common_ffi` | `app/lib/` |
| **Сетевое ядро** | Go `1.26.3`, `github.com/xtls/xray-core v1.260327.0`, `tun2socks/v2 v2.7.0` | `core/` |
| **Windows-рантайм** | Фоновая/консольная служба `frieren-service.exe` + `wintun.dll` + WinINet system proxy | `core/cmd/service/`, `core/tun/tun_windows.go`, `core/sysproxy/` |
| **Android-рантайм** | Kotlin `FrierenVpnService` (`VpnService`) + `MainActivity` + `FrierenTileService` + `gomobile` (`libfrierencore.aar`) | `app/android/app/src/main/kotlin/vpn/frieren/app/`, `core/cmd/mobile/` |
| **Десктоп-оболочка** | `window_manager`, `tray_manager`, `app_links` | `app/lib/main.dart` |

---

## 2. Структура монорепозитория (`frieren_app/`)

```text
frieren_app/
├── .gitea/workflows/
│   ├── ci-core-and-tests.yml         # CI: go vet + go test -race и flutter analyze + flutter test
│   └── release-build.yml             # Релизный workflow
├── assets/geo/                       # Папка под локальные geoip.dat / geosite.dat (качаются в runtime в AppSupport/geo)
├── scripts/
│   ├── build_core.ps1                # Сборка Windows frieren-service.exe и Android libfrierencore.aar (-Windows / -Android / -All)
│   └── update_xray.ps1               # Обновление github.com/xtls/xray-core, тесты Go и пересборка бинарников (-WithGeo / -All)
├── installer/windows/
│   └── frieren_vpn.iss               # InnoSetup скрипт установщика Windows
├── core/                             # Go-ядро (module frieren.vpn/core)
│   ├── cmd/
│   │   ├── service/                  # Windows TCP JSON-RPC служба (127.0.0.1:47912)
│   │   └── mobile/                   # Экспорт для gomobile (StartVPN, StopVPN, ProtectSocket и др.)
│   ├── configbuilder/                # Генератор Xray JSON (TUN/Proxy, FakeDNS, Fragment, Mux, Routing, DNS)
│   ├── crypto/                       # Дешифратор зашифрованных ссылок и проверка HWID
│   ├── engine/                       # Жизненный цикл Xray instance, Stats loop, кольцевой буфер логов, sysproxy
│   ├── geo/                          # Загрузчик/обновление geoip.dat и geosite.dat
│   ├── ipc/                          # JSON-RPC 2.0 (NDJSON) сервер и рассылка событий клиентам
│   ├── parser/                       # Парсер URI (vless, vmess, trojan, ss, hy2, socks, json, crypt)
│   ├── ping/                         # Батчевый пинг (TCP / Proxy GET / ICMP) с обходом TUN через DirectInterface
│   ├── routing/                      # Хелперы правил маршрутизации
│   ├── subscription/                 # Загрузка подписок по HTTP, разбор заголовков Happ (userinfo, announce, expire, hwid)
│   ├── sysproxy/                     # Системный прокси Windows + DetectConflicts / ResolveConflicts
│   ├── tun/                          # TUN <-> Xray мост (WinTUN на Windows, fd на Android)
│   └── types/                        # Общие Go DTO-структуры
└── app/                              # Flutter-клиент
    ├── assets/
    │   ├── icons/                    # app_icon.ico, app_icon.jpg
    │   └── sprites/                  # frieren_idle.png, frieren_sleep.png, frieren_connected_staff.png,
    │                                 # frieren_connected_throne.png, frieren_mimic_error.png, frieren_chibi_smol.jpg
    ├── android/app/src/main/         # Kotlin-обвязка (AndroidManifest, MainActivity, FrierenVpnService, FrierenTileService)
    ├── windows/                      # C++/Win32 runner
    ├── test/frieren_theme_test.dart  # Widget & unit тесты (темы, AppStrings, Hero, Settings, Banner, Promo)
    └── lib/
        ├── main.dart                 # Точка входа, окно/трей Windows, навигация (_MainShell), TickerMode + lifecycle
        ├── app/
        │   ├── providers.dart        # Riverpod-провайдеры, VpnController, ProcessBannerNotifier
        │   ├── l10n/app_strings.dart # Полный RU/EN словарь (FrierenLocaleScope + AppStrings)
        │   ├── theme/frieren_theme.dart # Светлая и тёмная темы + FrierenThemeTokens
        │   └── widgets/process_banner.dart # Верхний живой баннер процессов (TopProcessBanner)
        ├── core_bridge/
        │   ├── vpn_backend.dart      # Абстрактный контракт UI <-> Core
        │   ├── windows_backend.dart  # Реализация для Windows (TCP JSON-RPC 127.0.0.1:47912)
        │   ├── android_backend.dart  # Реализация для Android (MethodChannel + EventChannel)
        │   ├── stub_backend.dart     # Заглушка для прочих платформ
        │   └── dto/models.dart       # Dart DTO (VpnStatusDto, TrafficStatsDto, LogEntryDto, SubscriptionModel и др.)
        ├── data/db/app_database.dart # SQLite-база (sqflite / sqflite_common_ffi, версия схемы 2)
        └── features/
            ├── home/                 # Главный экран, кнопка Connect/Disconnect, _SpeedMetricsStrip, список нод
            ├── home/widgets/frieren_mascot_card.dart # Статус-бейдж маскота FrierenMascotHero
            ├── subscriptions/        # Управление подписками, импорт, пинг, SubscriptionHeaderActions
            ├── routing/              # Профили маршрутизации, правила доменов/IP, DNS, Geo-обновление, Per-App Proxy
            ├── settings/             # Настройки интерфейса, туннеля, пинга, HWID, системного прокси
            ├── diagnostics/          # stats_screen.dart (статистика) и logs_screen.dart (логи по категориям)
            ├── import/               # qr_scanner_screen.dart (мобильный сканер QR)
            └── promo/                # NoSubscriptionPromoCard (ссылка на @FrierenVPN_Support_bot и сайт) и FrierenPromoBanner
```

---

## 3. Архитектура взаимодействия UI ↔ Сетевое ядро

### 3.1. Единый контракт `VpnBackend` (`app/lib/core_bridge/vpn_backend.dart`)
Все платформы работают через общий абстрактный интерфейс:
- Жизненный цикл: `init()`, `start(startRequest)`, `stop()`, `restart(startRequest)`, `getStatus()`, `dispose()`.
- Потоки событий: `watchState()`, `watchStats()`, `watchLogs()`, `recentLogs()`.
- Утилиты ядра: `parseInput()`, `fetchSubscription()`, `pingBatch()`, `updateGeoFiles()`.
- Конфликты и Per-App: `detectConflicts()`, `resolveConflicts()`, `getInstalledApps()`.

### 3.2. Windows (`WindowsVpnBackend` ↔ `core/cmd/service`)
- **Транспорт:** локальный TCP JSON-RPC 2.0 (построчный NDJSON) на `127.0.0.1:47912` (`coreHost` / `corePort` в `app/lib/core_bridge/windows_backend.dart`).
- **Автозапуск:** если служба ещё не слушает порт, `WindowsVpnBackend` ищет `frieren-service.exe` рядом с приложением или в `core/build/` и запускает её.
- **RPC-методы (`core/ipc/server.go`):**
  - `core.version` (возвращает версию ядра + реальную `xray_version` и статус `geoip.dat`/`geosite.dat`), `geo.status`, `vpn.status`, `vpn.start`, `vpn.stop`, `vpn.restart`
  - `vpn.detect_conflicts`, `vpn.resolve_conflicts`
  - `logs.recent`, `import.parse`, `subscription.fetch`, `ping.batch`, `geo.update`
- **Push-уведомления ядра:** `event.vpn_state`, `event.traffic_stats`, `event.log_line`, `event.download_progress` (живой прогресс загрузки подписок и `geosite.dat`/`geoip.dat` в `TopProcessBanner`).
- **TUN и Proxy:** в режиме `tun` используется `WinTUN` (`wintun.dll` + `core/tun/tun_windows.go`), в режиме `system_proxy` — WinINet (`core/sysproxy/`).
- **Быстрая оптимизация пинга:** `ping.batch` при активном TUN-подключении автоматически передаёт `DirectInterface` физического адаптера, чтобы пинг нод шёл напрямую в обход туннеля.

### 3.3. Android (`AndroidVpnBackend` ↔ Kotlin ↔ `gomobile`)
- **Flutter ↔ Kotlin (`MainActivity.kt`):**
  - `MethodChannel("vpn.frieren.app/methods")`: `initCore`, `startVpn`, `stopVpn`, `getStatus`, `recentLogs`, `parseInput`, `fetchSubscription`, `pingBatch`, `updateGeoFiles`, `getInstalledApps`.
  - `EventChannel`: `vpn.frieren.app/state`, `vpn.frieren.app/stats`, `vpn.frieren.app/logs`.
- **Kotlin VPN-сервис (`FrierenVpnService.kt`):**
  - Создаёт TUN-интерфейс через `VpnService.Builder` (MTU `1500`, `172.19.0.1/30`, DNS `1.1.1.1`), применяет Per-App Proxy (`allow` / `bypass`, по умолчанию исключает собственный `packageName`), передаёт `tun.fd` в `Mobile.startVPN(...)`.
  - Реализует `mobile.CoreCallback` (`onState`, `onStats`, `onLog`, `protectSocket(fd)`).
  - Также имеется плитка быстрых настроек `FrierenTileService.kt`.
- **Go Mobile (`core/cmd/mobile/mobile.go`):**
  - Оборачивает `engine.Engine` и регистрирует `internet.RegisterDialerController` в `xray-core` для вызова `cb.ProtectSocket(int(fd))` на каждом исходящем сокете (защита от петли маршрутизации через TUN).

---

## 4. Локальная база данных (`AppDatabase`, `app/lib/data/db/app_database.dart`)

Используется SQLite (`sqflite` на Android, `sqflite_common_ffi` на десктопе), файл `frieren_vpn.db` в `ApplicationSupportDirectory`, текущая версия схемы: **2**.

Таблицы:
1. `subscriptions` — подписки, лимиты (`traffic_used`, `traffic_total`, `expires_at`), Happ-метаданные (`support_url`, `web_page_url`, `announce_text`, `provider_id`, `custom_user_agent`, `hide_settings`, `always_hwid`, `auto_update_on_open`, `ping_on_open`, `is_frieren_native`, `full_xray_json`).
2. `server_nodes` — серверы подписок (`protocol`, `address`, `port`, `raw_uri`, `outbound_json`, `last_ping_ms`, `country_code`).
3. `routing_profiles` — профили маршрутизации, настройки DNS (`remote_dns_*`, `domestic_dns_*`), `geoip_url`, `geosite_url`, блокировка редактирования `is_locked`.
4. `routing_rules` — правила (`domain`, `ip`, `geosite`, `geoip`) с действиями (`proxy`, `direct`, `block`).
5. `app_split_rules` — список приложений для Per-App Proxy (`allow` / `bypass`).
6. `app_settings` — одиночная строка (`id = 1`): `active_subscription_id`, `active_node_id`, `tunnel_mode`, `per_app_mode`, настройки пинга, `fragment_*`, `mux_*`, `fake_dns_enabled`, `sniffing_enabled`, `theme_mode` (`system`/`dark`/`light`), `locale` (`ru`/`en`), и др.

---

## 5. UI, оптимизации производительности и UX-детали

1. **Изоляция перерисовок и мгновенная смена темы:**
   - В `MaterialApp` задано `themeAnimationDuration: Duration.zero` — переключение Dark/Light происходит мгновенно без лага 200-мс анимации темы.
   - Корневой `_FrierenVpnAppState` через `settingsProvider.select(...)` следит только за `(themeMode, locale)`, а обновление меню трея вынесено в `ref.listenManual(...)`.
   - На главном экране счётчик скорости выделен в `_SpeedMetricsStrip` (`ConsumerWidget`), поэтому ежесекундные события `trafficStatsProvider` не перерисовывают дерево нод.
2. **Экономия ресурсов в фоне (Android и Desktop):**
   - `_MainShellState` реализует `WidgetsBindingObserver`: в состояниях `paused` / `hidden` / `detached` выставляется `_inBackground = true`, отключая `TickerMode` на всех вкладках.
   - Неактивные вкладки в `IndexedStack` всегда обернуты в `TickerMode(enabled: !_inBackground && _index == i)` + `RepaintBoundary`.
   - Спрайты и иконки декодируются с `cacheWidth` (`180`–`380`), чтобы не держать в памяти лишние мегабайты RGBA-буферов.
   - В `core/engine/engine.go`: кольцевой буфер логов ограничен `500` строками, а `statsLoop` снижает частоту опроса Xray Stats с `1s` до `3s` при простое (без повторной отправки одинаковых `0 B/s`); `connIdle` в `core/configbuilder/builder.go` равен `180` сек.
3. **Унифицированный стиль и локализация:**
   - Все экраны (`Home`, `Subscriptions`, `Routing`, `Settings`, `Statistics`, `Logs`) полностью переведены на RU/EN через `AppStrings` (`app/lib/app/l10n/app_strings.dart`).
   - Выпадающие меню (`DropdownButton`), переключатели `Switch`, элементы `ListTile` и карточки подписок приведены к единому скруглённому стилю `FrierenTheme`.
   - При запуске на Windows автоматически проверяются конфликтующие VPN-подключения, есть системный трей с быстрым выбором сервера и верхний `TopProcessBanner` для долгих операций.
   - На пустых экранах без подписок показан блок `NoSubscriptionPromoCard` со ссылкой на `@FrierenVPN_Support_bot` и заготовкой под сайт.

---

## 6. Текущий статус и план по Android (на следующую сессию)

На данный момент **Windows-версия** полностью рабочая (Go-ядро компилируется и проходит тесты, Flutter UI проходит `flutter analyze` без ошибок и все 6 unit/widget тестов).

**Что осталось сделать для запуска и полировки Android:**
1. **Инициализировать Gradle-проект в `app/android/`:**
   - Сейчас в `app/android/` лежат только `local.properties` и `app/src/main/` (`AndroidManifest.xml`, `MainActivity.kt`, `FrierenVpnService.kt`, `FrierenTileService.kt`, ресурсы). Gradle-скрипты (`build.gradle.kts`, `settings.gradle.kts`, `gradle/`) ещё не сгенерированы.
   - Сделать: сохранить/не затереть `app/android/app/src/main/`, сгенерировать недостающую структуру через `flutter create --platforms=android .` (или аккуратно перенести файлы во временную папку и вернуть обратно).
2. **Собрать нативное Go-ядро под Android (`libfrierencore.aar`):**
   - Убедиться, что установлены Android SDK, NDK и `gomobile` (`gomobile init`).
   - Запустить `.\scripts\build_core.ps1 -Android` — скрипт положит `libfrierencore.aar` (`arm64` + `armeabi-v7a`) в `app/android/app/libs/`.
   - Подключить `implementation(files("libs/libfrierencore.aar"))` в `app/android/app/build.gradle(.kts)`.
3. **Проверить Android-специфику в Kotlin/Manifest:**
   - Проверить `minSdk`, `targetSdk`, `compileSdk`, `namespace "vpn.frieren.app"`.
   - Проверить разрешения в `AndroidManifest.xml` (`INTERNET`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_SPECIAL_USE` для Android 14+, `POST_NOTIFICATIONS` для Android 13+, `QUERY_ALL_PACKAGES` для Per-App Proxy, `BIND_VPN_SERVICE`).
   - Проверить жизненный цикл `FrierenVpnService`: корректный `startForeground` с типом `specialUse`, передача `protectSocket`, остановка из шторки и через `FrierenTileService`, отображение статистики и логов в UI.
   - Убедиться, что базовые `geoip.dat` / `geosite.dat` корректно копируются или скачиваются при первом старте на Android, и что пинг / маршрутизация / фрагментация работают внутри Android TUN.
4. **Сборка и тестирование APK:**
   - Собрать `flutter build apk --debug` / `--release` и протестировать на устройстве/эмуляторе.

---

## 7. Быстрые команды проверки и сборки

```powershell
# 1. Проверка и тесты Go-ядра (из frieren_app/core)
go vet ./...
go test -v ./...
go build -ldflags="-s -w" -o build/frieren-service.exe ./cmd/service

# 2. Сборка Go-ядра скриптом (из frieren_app)
.\scripts\build_core.ps1 -Windows
.\scripts\build_core.ps1 -Android   # после настройки Android NDK + gomobile

# 3. Проверка и тесты Flutter (из frieren_app/app)
flutter pub get
flutter analyze --no-fatal-infos
flutter test -r expanded

# 4. Локальный запуск на Windows (служба в окне от администратора + UI)
.\core\build\frieren-service.exe -console
flutter run -d windows
```
