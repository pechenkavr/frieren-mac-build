# FrierenVPN App — Полная документация проекта (Architecture & Handoff Guide)

Этот документ описывает устройство монорепозитория **FrierenVPN App** (`frieren_app/`), контракты между Flutter UI и Go-ядром (Xray + Sing-box), схему БД, реализованные функции и пайплайн сборки под все 4 платформы. Документ можно передавать в новую сессию как исчерпывающий контекст по проекту.

---

## 1. Обзор и технологический стек

**FrierenVPN App** (текущая версия **`1.0.55+264`**) — открытый кроссплатформенный VPN/Xray-клиент от сервиса FrierenVPN (**Windows**, **Android**, **Linux**, **macOS**) с поддержкой импорта подписок и ссылок любых VPN-провайдеров и формата **Happ** (`vless`, `vmess`, `trojan`, `ss`, `hy2`, `wireguard`/`wg` + `.conf`, `socks`, `http`, raw Xray JSON, Clash YAML, sing-box JSON, `frierenvpn://`, `happ://`, `sub://`, `ssconf://`, `clash://`, `sing-box://`, `singbox://`, `incy://`, `v2raytun://`, `v2rayng://`, `streisand://`, `karing://`).

| Слой | Технологии | Расположение |
| :--- | :--- | :--- |
| **UI & состояние** | Flutter (Dart `>=3.4.0`), `flutter_riverpod ^2.6.1`, `sqflite` / `sqflite_common_ffi` | `app/lib/` |
| **Сетевое ядро** | Go `1.26.3`, `github.com/xtls/xray-core v1.260327.0`, `tun2socks/v2 v2.7.0`, кастомный `core/hy2` (`apernet/quic-go`), внешний движок **`sing-box v1.14.12`** (`core/singbox/`) | `core/` |
| **Desktop-рантайм** | Фоновая/консольная служба `frieren-service` (WinTUN: `FrierenTUN` / `FrierenXrayTUN` / `FrierenSingBox` на Win, `frieren0` на Linux, `utun` на macOS) + `sysproxy` | `core/cmd/service/`, `core/tun/`, `core/singbox/`, `core/sysproxy/` |
| **Android-рантайм** | Kotlin `FrierenVpnService` (`VpnService`, `arm64-v8a`) + `MainActivity` + `FrierenTileService` + `gomobile` (`libfrierencore.aar`, 16KB) | `app/android/app/src/main/kotlin/vpn/frieren/app/`, `core/cmd/mobile/` |
| **Десктоп-оболочка** | `window_manager`, `tray_manager`, `app_links` | `app/lib/main.dart` |
| **Порталы (внешние репо)** | Портал загрузок `download.frieren.lol` (`../frieren_app_site`) и основной сайт `site.frieren.lol` (`../frieren_main_site`) | вне `frieren_app/` |

---

## 2. Структура монорепозитория (`frieren_app/`)

```text
frieren_app/
├── .gitea/workflows/
│   ├── ci-core-and-tests.yml         # CI: go vet + go test -race и flutter analyze + flutter test
│   └── release-build.yml             # Релиз-сборка Android .apk (arm64-v8a) и Linux x64 .deb + публикация по scp/ssh
├── .github/workflows/
│   ├── build-windows.yml             # Сборка Windows .exe (InnoSetup + sing-box.exe + опциональный SignPath.io)
│   └── build-macos.yml               # Сборка macOS .dmg (включая sing-box)
├── LICENSE                           # MIT (требование SignPath Foundation)
├── README.md                         # Описание проекта, Code Signing Policy & Privacy Policy
├── DESIGN.md                         # Дизайн-система и спецификация UI клиента
├── DEPLOY_GUIDE.md                   # Инструкция по релизу и деплою обновлений
├── PROJECT_DOCS.md                   # Этот документ (Architecture & Handoff Guide)
├── MOTION_REDESIGN_CHANGELOG.md      # История редизайна анимаций
├── assets/geo/                       # Папка под локальные geoip.dat / geosite.dat (качаются в runtime в AppSupport/geo)
├── scripts/
│   ├── build_core.ps1                # Сборка Windows frieren-service.exe и Android libfrierencore.aar (-Windows / -Android / -All / -IncludeEmulator, 16KB page-aligned)
│   ├── publish_windows.ps1           # Локальная сборка и публикация Windows-установщика
│   ├── update_xray.ps1               # Обновление github.com/xtls/xray-core, тесты Go и пересборка бинарников (-WithGeo / -All)
│   ├── generate_release_manifest.py  # Генерация updates/versions.json и updates/mirrors.json со SHA-256
│   └── sync_mirror.sh                # Cron-синк зеркал с updates.frieren.lol с проверкой SHA-256
├── installer/windows/
│   └── frieren_vpn.iss               # InnoSetup скрипт установщика FrierenVPN App (.exe + wintun.dll + sing-box.exe)
├── core/                             # Go-ядро (module frieren.vpn/core)
│   ├── cmd/
│   │   ├── service/                  # Desktop JSON-RPC служба (TCP 127.0.0.1:47912 на Win, Unix-сокет /tmp/frieren_vpn_core.sock на !windows)
│   │   └── mobile/                   # Экспорт для gomobile (StartVPN, StopVPN, ProtectSocket и др.)
│   ├── configbuilder/                # Генератор Xray JSON (TUN/Xray TUN/Proxy, FakeDNS, Fragment, Mux, Routing, DNS)
│   ├── crypto/                       # Дешифратор зашифрованных ссылок и проверка HWID
│   ├── engine/                       # Жизненный цикл Xray/Sing-box, Stats loop, кольцевой буфер логов, xray_tun_cleanup.go, sysproxy
│   ├── geo/                          # Загрузчик/обновление geoip.dat и geosite.dat
│   ├── hy2/                          # Кастомный Hysteria2 QUIC-транспорт (MaxDatagramFrameSize=16384, MultiDefragger, 4 МБ UDP-буферы)
│   ├── ipc/                          # JSON-RPC 2.0 (NDJSON) сервер и рассылка событий клиентам
│   ├── parser/                       # Парсер URI/конфигов (vless, vmess, trojan, ss, hy2, wg, socks, http, json, clash, sing-box, crypt)
│   ├── ping/                         # Батчевый пинг (Proxy GET / Proxy HEAD / TCP; icmp является алиасом на TCP) с обходом TUN через DirectInterface
│   ├── routing/                      # Хелперы правил маршрутизации
│   ├── singbox/                      # Генератор конфига sing-box v1.14+ (builder.go), раннер подпроцесса (runner.go), graceful shutdown
│   ├── subscription/                 # Загрузка подписок по HTTP, разбор заголовков Happ (userinfo, announce, expire, hwid)
│   ├── sysproxy/                     # Системный прокси Windows + DetectConflicts / ResolveConflicts
│   ├── tun/                          # TUN <-> Xray мост (WinTUN на Windows, fd на Android, 1 МБ UDP-форвардер gVisor)
│   └── types/                        # Общие Go DTO-структуры
└── app/                              # Flutter-клиент
    ├── assets/
    │   ├── icons/                    # app_icon.ico, app_icon.jpg
    │   └── sprites/                  # frieren_idle.png, frieren_sleep.png, frieren_connected_staff.png,
    │                                 # frieren_connected_throne.png, frieren_mimic_error.png, frieren_chibi_smol.jpg
    ├── android/app/src/main/         # Kotlin (MainActivity, FrierenVpnService, FrierenTileService) + XML-шторка/ресурсы
    ├── windows/                      # C++/Win32 runner
    ├── test/                         # 19 тестов: frieren_theme_test.dart (14), active_node_resolution_test.dart (4), tunnel_mode_switch_test.dart (1)
    └── lib/
        ├── main.dart                 # Точка входа, окно/трей Windows, навигация (_MainShell + SolairScrubberDock), TickerMode + lifecycle
        ├── app/
        │   ├── providers.dart        # Riverpod-провайдеры, VpnController, ProcessBannerNotifier, exitIpProvider, resolveActiveNode
        │   ├── l10n/app_strings.dart # Полный RU/EN словарь (FrierenLocaleScope + AppStrings)
        │   ├── theme/                # frieren_theme.dart (тёмная тема FrierenTheme.dark() + FrierenThemeTokens.dark), frieren_motion.dart
        │   └── widgets/              # process_banner.dart, motion_primitives.dart, cosmic_backdrop.dart, country_flag.dart
        ├── core_bridge/
        │   ├── vpn_backend.dart      # Абстрактный контракт UI <-> Core
        │   ├── windows_backend.dart  # Desktop-бэкенд (Windows / Linux / macOS; TCP JSON-RPC 127.0.0.1:47912)
        │   ├── android_backend.dart  # Реализация для Android (MethodChannel + EventChannel)
        │   ├── stub_backend.dart     # Заглушка для прочих платформ (например, iOS)
        │   └── dto/models.dart       # Dart DTO (VpnStatusDto, TrafficStatsDto, LogEntryDto, SubscriptionModel и др.)
        ├── data/db/app_database.dart # SQLite-база (sqflite / sqflite_common_ffi, версия схемы 4)
        └── features/
            ├── about/                # about_screen.dart (версия, URL-схемы, ссылки), app_update_service.dart (FrierenAppMeta, автообновления)
            ├── home/                 # Главный экран, кнопка Connect/Disconnect, _SpeedMetricsStrip, панель [TUN ▾] | [Proxy], список серверов
            ├── home/widgets/frieren_mascot_card.dart # Статус-бейдж маскота FrierenMascotHero
            ├── subscriptions/        # Управление подписками, импорт, пер-серверный пинг, widgets/subscription_actions_menu.dart
            ├── routing/              # Профили маршрутизации, правила доменов/IP, DNS, Geo-обновление, Per-App Proxy
            ├── settings/             # Настройки интерфейса, туннеля, пинга, HWID, системного прокси, сброс до дефолтных
            ├── diagnostics/          # diagnostics_screen.dart (вкладка Монитор), stats_screen.dart и logs_screen.dart (с экспортом JSON)
            ├── import/               # qr_scanner_screen.dart (мобильный сканер QR)
            └── promo/                # promo_service.dart: NoSubscriptionPromoCard (@FrierenVPN_bot + site.frieren.lol) и FrierenPromoBanner
```

---

## 3. Архитектура взаимодействия UI ↔ Сетевое ядро

### 3.1. Единый контракт `VpnBackend` (`app/lib/core_bridge/vpn_backend.dart`)
Все платформы работают через общий абстрактный интерфейс:
- Жизненный цикл: `init()`, `start(startRequest)`, `stop()`, `restart(startRequest)`, `getStatus()`, `reconnectCore()`, `dispose()`.
- Потоки событий: `watchState()`, `watchStats()`, `watchLogs()`, `watchDownloadProgress()`, `watchPingResults()`, `recentLogs()`.
- Утилиты ядра: `getCoreVersion()`, `getGeoStatus()`, `parseInput()`, `fetchSubscription()`, `pingBatch()`, `updateGeoFiles()`.
- Конфликты и Per-App: `detectConflicts()`, `resolveConflicts()`, `getInstalledApps()`.

### 3.2. Desktop (`WindowsVpnBackend` ↔ `core/cmd/service`)
- **Транспорт:** локальный TCP JSON-RPC 2.0 (построчный NDJSON) на `127.0.0.1:47912` (`coreHost` / `corePort` в `app/lib/core_bridge/windows_backend.dart`; на `!windows` `core/ipc/pipe_unix.go` поддерживает Unix-сокет `/tmp/frieren_vpn_core.sock`).
- **Автозапуск:** если служба ещё не слушает порт, `WindowsVpnBackend` ищет `frieren-service.exe` рядом с приложением или в `core/build/` и запускает её с `-geodir`.
- **RPC-методы (`core/ipc/server.go`):**
  - `core.version` (возвращает версию ядра + реальную `xray_version` и статус `geoip.dat`/`geosite.dat`), `core.shutdown`, `geo.status`, `vpn.status`, `vpn.start`, `vpn.stop`, `vpn.restart`
  - `vpn.detect_conflicts`, `vpn.resolve_conflicts`
  - `logs.recent`, `import.parse`, `crypto.decrypt_frieren`, `subscription.fetch`, `ping.batch`, `geo.update`
- **Push-уведомления ядра:** `event.vpn_state`, `event.traffic_stats`, `event.log_line`, `event.download_progress` (живой прогресс загрузки подписок и `geosite.dat`/`geoip.dat` в `TopProcessBanner`), `event.ping_result` (потоковая отдача пинга нод).
- **Четыре режима туннелирования:**
  - `tun` — gVisor `tun2socks` + WinTUN `FrierenTUN` (`172.29.0.1/30`, `fdfe:dcba:9876::1/126`);
  - `xray_tun` — нативный Xray TUN + WinTUN `FrierenXrayTUN` (`172.29.1.1/30`, `fdfe:dcba:9878::1/126`, с принудительной очисткой `closeXrayTunInbound`);
  - `sing_box` — внешний процесс `sing-box.exe v1.14.12` + `FrierenSingBox` (`172.30.0.1/30`, `fdfe:dcba:9877::1/126`, `mixed` stack);
  - `system_proxy` — WinINet (`core/sysproxy/`).
- **Быстрая оптимизация пинга:** `ping.batch` при активном TUN-подключении (`tun` / `xray_tun` / `sing_box`) автоматически передаёт `DirectInterface` физического адаптера, чтобы пинг нод шёл напрямую в обход туннеля.

### 3.3. Android (`AndroidVpnBackend` ↔ Kotlin ↔ `gomobile`)
- **Flutter ↔ Kotlin (`MainActivity.kt`):**
  - `MethodChannel("vpn.frieren.app/methods")`: `initCore`, `coreVersion`, `startVpn`, `stopVpn`, `getStatus`, `recentLogs`, `parseInput`, `fetchSubscription`, `pingBatch`, `updateGeoFiles`, `getInstalledApps`.
  - `EventChannel`: `vpn.frieren.app/state`, `vpn.frieren.app/stats`, `vpn.frieren.app/logs`, `vpn.frieren.app/progress` (`ProgressCallback` регистрируется в `initCore` через `Mobile.setProgressCallback(...)`, чтобы прогресс загрузки подписок и Geo-баз отображался до запуска VPN-туннеля).
- **Kotlin VPN-сервис (`FrierenVpnService.kt`):**
  - Создаёт TUN-интерфейс через `VpnService.Builder` (фиксированный MTU `1280`, IPv4 `172.19.0.1/30`, DNS `1.1.1.1`, безусловный IPv6-захват `fdfe:dcba:9876::1/126` + `::/0` для предотвращения IPv6-утечек), применяет Per-App Proxy (`allow` / `bypass`, по умолчанию исключает собственный `packageName`), передаёт `tun.fd` в `Mobile.startVPN(...)`.
  - Реализует `mobile.CoreCallback` (`onState`, `onStats`, `onLog`, `onProgress`, `protectSocket(fd)`).
  - Стилизованная шторка уведомлений (`notification_frieren_compact.xml` / `notification_frieren_expanded.xml`, `DecoratedCustomViewStyle`): один аватар Фрирен, компактная строка скорости и трафика (`↓ ... • ↑ ... • Всего: ...`), полноширинный ряд из 3 кнопок (**`⇄ Сервер`** / `ACTION_NEXT_SERVER` открывает список серверов в `MainActivity`, **`Отключить`** / `ACTION_STOP`, **`Открыть`**).
  - Плитка быстрых настроек `FrierenTileService.kt` с совместимостью `PendingIntent` под Android 14–17 (API 34+).
- **Go Mobile (`core/cmd/mobile/mobile.go`):**
  - Оборачивает `engine.Engine`, регистрирует `ProgressCallback` для UI и `internet.RegisterDialerController` в `xray-core` для вызова `cb.ProtectSocket(int(fd))` на каждом исходящем сокете (защита от петли маршрутизации через TUN).
  - Релизная сборка в CI (`.gitea/workflows/release-build.yml`) собирает `arm64-v8a` (`gomobile -androidapi 24 -target=android/arm64` + `abiFilters = ["arm64-v8a"]` в `build.gradle.kts`, флаг `CGO_LDFLAGS="-Wl,-z,max-page-size=16384"` для 16KB page size на Android 15–17). Локальный скрипт `scripts/build_core.ps1 -Android` дополнительно поддерживает `-IncludeEmulator` (`amd64`).

---

## 4. Локальная база данных (`AppDatabase`, `app/lib/data/db/app_database.dart`)

Используется SQLite (`sqflite` на Android, `sqflite_common_ffi` на десктопе), файл `frieren_vpn.db` в `ApplicationSupportDirectory`, текущая версия схемы: **4**.

Таблицы:
1. `subscriptions` — подписки, лимиты (`traffic_used`, `traffic_total`, `expires_at`), Happ-метаданные (`support_url`, `web_page_url`, `announce_text`, `provider_id`, `custom_user_agent`, `hide_settings`, `always_hwid`, `auto_update_on_open`, `ping_on_open`, `is_frieren_native`, `full_xray_json`).
2. `server_nodes` — серверы подписок (`protocol`, `address`, `port`, `raw_uri`, `outbound_json`, `last_ping_ms`, `country_code`).
3. `routing_profiles` — профили маршрутизации, настройки DNS (`remote_dns_*`, `domestic_dns_*`, включая `domestic_dns_domain`), `route_order`, `geoip_url`, `geosite_url`, блокировка редактирования `is_locked`.
4. `routing_rules` — правила (`domain`, `ip`, `geosite`, `geoip`) с действиями (`proxy`, `direct`, `block`).
5. `app_split_rules` — список приложений для Per-App Proxy (`allow` / `bypass`).
6. `app_settings` — одиночная строка (`id = 1`): `active_subscription_id`, `active_node_id`, `tunnel_mode`, `per_app_mode`, настройки пинга, `fragment_*`, `mux_*`, `fake_dns_enabled`, `sniffing_enabled`, `locale` (`ru`/`en`), и др.
7. `promo_cache` — локальный кэш промо-баннеров (`promo_service.dart`).

---

## 5. UI, оптимизации производительности и UX-детали

1. **Изоляция перерисовок и единая тёмная тема:**
   - Приложение использует фирменную тёмную тему `FrierenTheme.dark()` (`themeMode: ThemeMode.dark`, `themeAnimationDuration: Duration.zero`); корневой `_FrierenVpnAppState` через `settingsProvider.select(...)` следит за `locale`, а обновление меню трея вынесено в `ref.listenManual(...)`.
   - На главном экране счётчик скорости выделен в `_SpeedMetricsStrip` (`ConsumerWidget`), поэтому обновления `trafficStatsProvider` не перерисовывают дерево нод.
2. **Экономия ресурсов в фоне (Android и Desktop):**
   - `_MainShellState` реализует `WidgetsBindingObserver`: в состояниях `paused` / `hidden` / `detached` выставляется `_inBackground = true`, отключая `TickerMode` на всех вкладках.
   - Неактивные вкладки в `IndexedStack` всегда обернуты в `TickerMode(enabled: !_inBackground && _index == i)` + `RepaintBoundary`.
   - Спрайты и иконки декодируются с `cacheWidth` (`180`–`380`), чтобы не держать в памяти лишние мегабайты RGBA-буферов.
   - В `core/engine/engine.go`: кольцевой буфер логов ограничен `500` строками, а `statsLoop` снижает частоту опроса Xray Stats с `2s` до `4s` при простое (без повторной отправки одинаковых `0 B/s`); `connIdle` в `core/configbuilder/builder.go` равен `300` сек.
3. **Унифицированный стиль и локализация:**
   - Все экраны (5 вкладок `SolairScrubberDock`: `Home`, `Subscriptions`, `Routing`, `Diagnostics` [`Statistics` + `Logs`], `Settings` + экран `About`) полностью переведены на RU/EN через `AppStrings` (`app/lib/app/l10n/app_strings.dart`).
   - Выпадающие меню (`showFrierenMenu`), переключатели `Switch`, элементы `ListTile` и карточки подписок приведены к единому скруглённому стилю `FrierenTheme`.
   - При запуске на Windows автоматически проверяются конфликтующие VPN-подключения, есть системный трей с быстрым выбором сервера и верхний `TopProcessBanner` для долгих операций.
   - На пустых экранах без подписок (и в компактной шапке на мобильной главной странице) показан блок `NoSubscriptionPromoCard` со ссылками на `@FrierenVPN_bot` и `https://site.frieren.lol` (`FrierenAppMeta.mainSiteUrl`). Когда подписка добавлена, список серверов на телефоне отображается сразу под панелью управления без перехода на другую вкладку.

---

## 6. Текущий статус платформ (Windows и Android)

Обе платформы (**Windows** и **Android**, включая Android 14–17 / 16KB page alignment) собраны и работают:
1. **Gradle-проект и ресурсы Android (`app/android/`):**
   - Настроены `settings.gradle.kts`, `build.gradle.kts`, `app/build.gradle.kts` (`abiFilters += listOf("arm64-v8a")`, автовыбор NDK, `useLegacyPackaging = false`, Java/Kotlin 17, `implementation(files("libs/libfrierencore.aar"))`), `AndroidManifest.xml` (`INTERNET`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_SPECIAL_USE`, `POST_NOTIFICATIONS`, `QUERY_ALL_PACKAGES`, `BIND_VPN_SERVICE`).
   - Стилизованная Android-шторка уведомлений (`notification_frieren_compact.xml`, `notification_frieren_expanded.xml`, цвета day/night, кнопки выбора сервера/отключения/открытия) и `FrierenTileService`.
2. **Адаптивный UI и мобильные исправления:**
   - Вкладки `Subscriptions` (адаптивная 1/2-рядная панель импорта через `LayoutBuilder`, `maxWidth < 520`), `Diagnostics` (`Logs` с категориями и экспортом JSON), `About` (URL-схемы `frierenvpn://`/`happ://` и автообновление), экран `Home` (компактная промо-шапка и список серверов под карточкой управления на телефоне), векторные флаги стран (`CountryFlagIcon`).
3. **Нативное ядро и проверки:**
   - `go vet ./...` и `go test ./...` в `core/` проходят без ошибок.
   - Релизный `libfrierencore.aar` собирается под `arm64-v8a` в CI (`.gitea/workflows/release-build.yml`); для локальной отладки на эмуляторе доступен `.\scripts\build_core.ps1 -Android -IncludeEmulator`.
   - `flutter analyze --no-fatal-infos` и все **19 тестов** `flutter test -r expanded` (`frieren_theme_test.dart`, `active_node_resolution_test.dart`, `tunnel_mode_switch_test.dart`) пройдены.

---

## 7. Быстрые команды проверки и сборки

```powershell
# 1. Проверка и тесты Go-ядра (из frieren_app/core)
go vet ./...
go test -v ./...
go build -ldflags="-s -w" -o build/frieren-service.exe ./cmd/service

# 2. Сборка Go-ядра скриптом (из frieren_app)
.\scripts\build_core.ps1 -Windows
.\scripts\build_core.ps1 -Android -IncludeEmulator

# 3. Проверка и тесты Flutter (из frieren_app/app)
flutter pub get
flutter analyze --no-fatal-infos
flutter test -r expanded

# 4. Локальный запуск на Windows (служба в окне от администратора + UI)
.\core\build\frieren-service.exe -console
flutter run -d windows

# 5. Сборка и установка на Android / эмулятор
flutter build apk --debug
flutter build apk --release
```

---

## 8. Актуальные релизы `v1.0.42` – `v1.0.47` (26–30.12.2026)

- **`v1.0.42` (совместимость подписок и настроек):**
  - Гибкий `HappRoutingProfile.UnmarshalJSON`, обработка `Routing-Enable`, `url.PathUnescape` для Base64 `+`, `#`-комментариев в теле подписки, проброс `FullXrayJSON`, защита от HTML/JSON-ошибок.
  - Улучшен парсинг `trojan` с `:` в пароле, регистронезависимых схем `VMESS://`, WireGuard (`AllowedIPs`, multi-peer), Clash YAML транспортов, sing-box массивов `host`/`spider_x`, гарды для Fragment/Mux.
  - Починены `DomesticDNSDomain` end-to-end, `RouteOrder` в SQLite (`version: 4`), и открытие приложения по долгому нажатию на Android QS Tile (`QS_TILE_PREFERENCES`).
- **`v1.0.43` (производительность маршрутизации и TUN):**
  - Исправлен баг `UseIPv4v6` (Xray принимает только `UseIP`/`UseIPv4`/`UseIPv6`/`UseSys`) → строго `UseIPv4` при `prefer_v4`/`disable`.
  - Включены `serveStale: true`, `domainMatcher: "hybrid"`, `sniffing.routeOnly: !useFakeDNS` (исправляет лишние DNS-запросы и проблемы с IP-pinned потоками Telegram MTProto).
  - Согласован Android MTU `1280` (`FrierenVpnService.kt` + `t2s_safe.go`), настроены `policy.levels.0` (`bufferSize: 512`, `uplinkOnly: 2`, `downlinkOnly: 5`, `connIdle: 300`, `handshake: 6`) и gVisor TCP SACK / ranged buffers.
- **`v1.0.44` (`1.0.44+253`, фикс спама ошибок Xray DNS):**
  - В `core/configbuilder/builder.go` добавлен защищённый словарь `knownDoHHosts` (`cloudflare-dns.com`, `dns.google`, `common.dot.dns.yandex.net`, `dns.quad9.net`, `dns10.quad9.net`) — дефолтный `RemoteDNSIP`/`DomesticDNSIP` больше не перезаписывает IP известных DoH-хостов (например, `common.dot.dns.yandex.net` не отравляется адресом `1.1.1.1` или `149.112.112.10`).
  - В `buildDNS` для всех domain-scoped domestic-серверов выставлен `skipFallback: true`, добавлены `disableFallbackIfMatch: true` и `enableParallelQuery: false` (устраняет попадание иностранных доменов в Yandex/Quad9 DNS и параллельные таймауты `context deadline exceeded` в логах при сохранении `serveStale: true`).
  - Для `common.dot.dns.yandex.net` (как и для Quad9) в приоритет ставится быстрый UDP `77.88.8.8` с прямым пином в `buildRouting`.
  - Версия обновлена в `app/pubspec.yaml`, `app_update_service.dart`, `.gitea/workflows/release-build.yml`, `.github/workflows/build-windows.yml`, `.github/workflows/build-macos.yml`.
  - Все тесты `go test ./...` в `core/` пройдены (включая регрессионный тест на защиту `common.dot.dns.yandex.net`).
- **`v1.0.45` (`1.0.45+254`, стабильность ID серверов и синхронизация активной ноды):**
  - **Стабильные `server_nodes.id` и сохранение пингов при обновлении подписки (`app/lib/data/db/app_database.dart`):** метод `saveSubscriptionResult` теперь сопоставляет обновлённые серверы `1-to-1` с существующими строками `server_nodes` (4 прохода матчинга), сохраняя их `id`, `last_ping_ms` / `last_ping_type` / `last_ping_at`, а также корректно обновляя `active_node_id` с учётом `activeNodeIdHint` и `activeServerNameHint` (чтобы активный сервер, например Финляндия, не сбрасывался на 1-й сервер после обновления подписки).
  - **Проброс `server_name` в статусе VPN (`core/types/types.go`, `core/engine/engine.go`, `app/lib/core_bridge/dto/models.dart`):** в `StartRequest` и `VpnStatus` / `VpnStatusDto` добавлено поле `server_name`, которое передаётся при запуске (`connectSelected`) и сохраняется в живом статусе ядра.
  - **Единое разрешение активного сервера (`resolveActiveNode` в `app/lib/app/providers.dart`):** унифицированный фолбек `status.nodeId` → `status.serverName` (с приоритетом `settings.activeSubscriptionId` и нормализацией через `formatServerDisplayName`) → `settings.activeNodeId` → первый сервер, используемый в Home, Subscriptions и Desktop Tray (`main.dart`).
  - **Переразрешение сервера после диалога конфликта VPN (`connectSelected`) и синхронизация на десктопе (`_onBackendState` / `_syncActiveNodeFromService`):** после асинхронной проверки/разрешения стороннего VPN-конфликта `connectSelected` повторно разрешает выбранный узел (`_reResolveNode`) на случай фонового обновления подписки, а `VpnController` автоматически синхронизирует `active_node_id` / `active_subscription_id` из живого статуса службы.
  - **Тесты:** добавлены unit/integration-тесты `app/test/active_node_resolution_test.dart` и Go-тест `TestVpnStatusAndStartRequestServerNameJSON` в `core/ipc/server_test.go`. Версия `1.0.45+254` обновлена в `app/pubspec.yaml` и `app_update_service.dart`.
- **`v1.0.46` (`1.0.46+255`, параметры Hysteria2 QUIC и автоподключение к быстрейшему серверу):**
  - **Hysteria2 парсинг и миграция `finalmask.quicParams` (`core/parser/parser.go`, `core/configbuilder/builder.go`):** `udphop` перенесён из устаревшего `hysteriaSettings.udphop` в `finalmask.quicParams.udpHop` (с автоматической миграцией уже сохранённых в БД узлов), добавлен парсинг `upmbps`/`downmbps`/`congestion` (`brutalUp`, `brutalDown`, `congestion`), заданы `keepAlivePeriod: 10`, `maxIdleTimeout: 30` и `udpIdleTimeout: 120`; `disablePathMTUDiscovery: true` оставлен только для мобильных сетей (Android/iOS), на ПК PMTUD включён.
  - **Увеличен UDP-таймаут `tun2socks` (`core/tun/t2s_safe.go`):** `tunnel.T().SetUDPTimeout(120 * time.Second)` предотвращает преждевременный разрыв долгих WebRTC/Discord UDP-сессий в паузах.
  - **Кнопка «Выбрать быстрейший» (`app/lib/app/providers.dart`):** `pickFastestNode()` теперь не только выбирает сервер с минимальным пингом, но и сразу вызывает `connectSelected(nodeId: best.id)` (подключает или переключает).
- **`v1.0.47` (`1.0.47+256`, кастомный `core/hy2` и 1 МБ UDP-буферы gVisor — фикс демок Discord и пиков пинга на Hysteria2):**
  - **Собственный Hysteria2 транспорт и прокси (`core/hy2/dialer.go`, `core/hy2/client.go`, `core/hy2/defrag.go`):** в `LoadXrayConfig` (`upgradeHysteriaOutbounds`) все `hysteria`-аутбаунды переподключаются на наш транспорт `frieren-hysteria` поверх встроенного `apernet/quic-go`, устраняя два жёстких ограничения стокового `xray-core`:
    - `MaxDatagramFrameSize = 16384` (вместо захардкоженных в Xray `1200` байт) — Hysteria2-сервер отправляет 1200–1350 Б видеопакеты Discord WebRTC целиком в одной QUIC-датаграмме без фрагментации.
    - 64-слотовый `MultiDefragger` с TTL 5с (вместо 1-слотового `Defragger` в Xray, который сбрасывал перемешанные фрагменты видеопотока).
    - Буферы OS UDP-сокета `SetReadBuffer` / `SetWriteBuffer` подняты до **4 МБ** (устраняет 64 КБ дропы Winsock и скачки пинга в войсе), очередь UDP-пакетов `udpMessageChanSize = 4096`.
  - **gVisor UDP-форвардер с 1 МБ буферами (`core/tun/t2s_safe.go`) и MTU `1500` на десктопе (`core/tun/tun.go`):** заменён дефолтный 32 КБ UDP-форвардер `tun2socks` на `installLargeBufferUDPForwarder` (1 МБ на ПК / 512 КБ на мобилках), а десктопный TUN MTU возвращён на `1500` для приёма полных входящих пакетов.
  - **Тесты:** добавлены `TestMultiDefraggerHandlesInterleavedVideoPackets` (`core/hy2/hy2_test.go`) и `TestLoadXrayConfigUpgradesHysteriaAndStartsCore` (`core/configbuilder/builder_test.go`). Версия `1.0.47+256` обновлена в `app/pubspec.yaml` и `app_update_service.dart`.

---

## Обновление от 2026-12-31 (`v1.0.48` – `v1.0.50`): Sing-box, Xray TUN, панель `TUN ▾ | Proxy`, пер-серверный пинг, Android ARM64, аудит ядра/UI и SignPath CI

- **Три TUN-движка + Proxy на Desktop (`tun` / `xray_tun` / `sing_box` / `system_proxy`):**
  - Добавлен полноценный движок **`Sing-box`** (`v1.14.12`): `core/singbox/builder.go`, `core/singbox/runner.go`, `proc_windows.go`, `proc_other.go`. Конвертирует `VLESS` (Reality/TLS/WS/gRPC/HTTPUpgrade/HTTP), `Hysteria2` (включая `salamander`, `udpHop`, `brutalUp/Down`), `VMess`, `Trojan`, `Shadowsocks`, `WireGuard` (формат `endpoints` для sing-box 1.14+), `SOCKS`/`HTTP`, правила маршрутизации (`RouteOrder` + `GlobalProxy`), DNS (в `v1.0.55` все клиентские запросы переведены на `remote` UDP:53 поверх `detour: "proxy"`, `direct` — `type: "local"`), `Per-App` (`process_name`), блокировку IPv6-утечек (`ip_version: 6 -> reject`), отдельную подсеть `172.30.0.1/30` + `fdfe:dcba:9877::1/126`, локальный `mixed` inbound для Exit IP и Clash API `/traffic` для живой телеметрии.
  - Graceful shutdown `sing-box` через `CTRL_BREAK_EVENT` (`CREATE_NEW_PROCESS_GROUP`) на Windows и `SIGINT` на Unix (корректный откат маршрутов и DNS); отслеживание неожиданного падения процесса (`SINGBOX_EXITED`); собственный PID `sing-box.exe` исключён из `DetectConflicts`.
  - Бинарник `sing-box` автоматически скачивается и упаковывается в CI (`.github/workflows/build-windows.yml`, `installer/windows/frieren_vpn.iss`, `.github/workflows/build-macos.yml`, `.gitea/workflows/release-build.yml`).
  - В `Xray TUN` (`core/configbuilder/builder.go`) исправлена маршрутизация DNS: правило порта 53 → `dns-out` теперь включает `tun-in` наряду с `socks-in` и `http-in`.
- **Компактная 2-слотовая панель `[TUN ▾] | [Proxy]` (`app/lib/features/home/home_screen.dart` + `motion_primitives.dart`):**
  - Скользящий физический ползунок (`AnimatedPositioned` + `FrierenMotion.easeInOutMorph`) между левым слотом TUN и правым `Proxy`, плавный `AnimatedSwitcher` при смене движка и вращение стрелки `▾` на 180°.
  - Вместо Material `PopupMenuButton` используется родной **`showFrierenMenu`** (расширен поддержкой `subtitle`, `alignLeft`, `selectedCheckColor`; `BorderRadius.circular(14)`, `ClipRRect`, скруглённые пункты `10px`). Клик по всей левой кнопке в TUN-режиме открывает выбор движка, а в `Proxy` возвращает запомненный TUN-движок.
- **Выходной IP, пер-серверный пинг и репинг (`home_screen.dart`, `subscriptions_screen.dart`):**
  - В шапке активного сервера отображается выходной IP (`exitIpProvider` через локальный прокси).
  - Пинг каждого отдельного сервера (`pingSingleNode`) работает на Главной и в Подписках; внутри пилюли пинга (`_PingPill` / `_PingBadge`) добавлена иконка обновления `↻`, тонкая рамка и кликабельный курсор.
  - В `SubscriptionsScreen` каждая подписка имеет независимый `ExpansionTile` и при выборе сервера во время активного VPN сразу переключает подключение на выбранный сервер.
- **Сжатие Android APK (ARM64) и равнозначные CTA (`build.gradle.kts`, `release-build.yml`, `promo_service.dart`):**
  - Сборка Android переведена на `arm64-v8a` (`gomobile -target=android/arm64 -ldflags="-s -w"`, `flutter build apk --release --target-platform android-arm64`), что сокращает размер APK с ~189 МБ до ~55–65 МБ.
  - В `NoSubscriptionPromoCard` кнопки `@FrierenVPN_bot` и `site.frieren.lol` оформлены равнозначно (в полной карточке — два `FilledButton.icon`, в компактной мобильной карточке — два равнозначных `MotionPressScale`-контейнера с адаптивным переносом).
- **Полный сброс настроек и комплексный аудит ядра/UI (`v1.0.50+259`):**
  - В `settings_screen.dart` добавлена заметная кнопка **«Сбросить настройки по умолчанию»** с диалогом подтверждения (сбрасывает все флаги, `tunnel_mode: 'tun'`, `mux_concurrency`, порты, IPv6, пинг, Per-App без удаления подписок и HWID).
  - Исправлены: `Fragment` (`mark: 255` убран — не ломает Android/non-root Linux), утечка QUIC-сокетов `core/hy2` (`hy2.CloseAll()` + расширенный ключ кеша), 2–4× завышение скорости и data race в `Engine.statsLoop`, гонка `Restart()` с WinTUN (`lastStoppedAt` 250мс), `DisableLog: true` без удаления инбаундов, `FakeDNS` без `Sniffing`, `nil`-паника в `parseVLESS`/`parseVMess`, баг `#support-url https://...` в `subscription.go`, `ping.batch` `DirectInterface` для всех 3 TUN-режимов, утечка IPv6 и фальшивый зелёный баннер при отказе VPN на Android (`FrierenVpnService.kt`, `android_backend.dart`), холодный старт `WindowsVpnBackend` (`-geodir`), двойной коннект из трея, отображение логов `sing-box` и ошибок обновления в `AboutScreen`, иконка удаления Windows (`UninstallDisplayIcon={app}\frieren_vpn.exe`).
- **Подготовка подписи Windows (`SignPath.io Foundation`):**
  - Добавлены `LICENSE` (MIT), разделы `Code Signing Policy` и `Privacy Policy` в `README.md`, и опциональный шаг `signpath/github-action-submit-signing-request@v3` в `.github/workflows/build-windows.yml` (активируется при задании `SIGNPATH_API_TOKEN` и `SIGNPATH_ORG_ID`).
- **Обновления `v1.0.51+260` – `v1.0.55+264`:**
  - **Фикс размонтирования дочерних виджетов в `SpotlightPerspectiveCard` (`motion_primitives.dart`):** `foregroundDecoration` теперь всегда передаёт `const BoxDecoration()` при `spot == null` (раньше переключение `null ↔ BoxDecoration` при `MouseRegion.onExit` убивало состояние `_TunnelModeQuickBarState` и дропдаунов при уводе мыши на пункт меню). Добавлен регрессионный тест с реальными событиями мыши `test/tunnel_mode_switch_test.dart` (весь набор Flutter-тестов `19/19 pass`).
  - **Фикс `Sing-box` DNS, `.ru`-доменов и логов (`core/singbox/builder.go`, `core/engine/engine.go`, `core/singbox/runner.go`):** все клиентские DNS-запросы (включая `.ru` — `ya.ru`, `git.nokotan.ru` и др.) резолвятся через `remote` (`1.1.1.1:53` поверх `"detour": "proxy"`), а не через прямой UDP:53 (`77.88.8.8`), который на Windows блокируется `strict_route: true` и даёт `context deadline exceeded`; сам трафик `.ru` при этом по-прежнему идёт напрямую (`outbound: "direct"`). Для `default_domain_resolver` используется `type: "local"`. Также добавлен пред-резолв домена VPN-сервера (`preResolveTunHostsLocked`) и удаление ANSI-кодов цветов из логов `sing-box`.
  - **Скрытие консольных окон на Windows (`core/tun/tun_windows.go`, `core/sysproxy/conflicts_windows.go`):** во все вызовы системных утилит добавлен флаг `CREATE_NO_WINDOW` (`0x08000000`).
  - **Экспорт логов в JSON (`logs_screen.dart`):** добавлена кнопка **«Скачать JSON»** (`Icons.download_rounded`), сохраняющая `frieren-logs-YYYYMMDD-HHMMSS.json` с метаданными (`app_version`, `platform`, `tunnel_mode`, `vpn_state`, `server`, `filter_tab`) и отфильтрованными записями (через `FilePicker.saveFile` на ПК или в хранилище приложения на Android).
  - **Фикс утечки WinTUN-сессии в `Xray TUN` и разделение адаптеров/подсетей (`v1.0.54+263`):**
    - В `xray-core v1.260327.0` (`proxy/tun/handler.go`) у `Handler` отсутствует `Close()`, из-за чего остановка `Xray TUN` оставляла адаптер WinTUN открытым до перезапуска `frieren-service.exe`, вызывая каскад ошибок (`set ipv6 address: The object already exists`, `ERROR_ALREADY_INITIALIZED`, `netsh set address: Этот объект уже существует`). Добавлен `core/engine/xray_tun_cleanup.go` (`closeXrayTunInbound`), принудительно закрывающий gVisor-стек и `WindowsTun` перед `inst.Close()`.
    - Все 3 TUN-режима на Windows разведены по уникальным именам адаптеров и подсетям IPv4/IPv6: `TUN` (`FrierenTUN`, `172.29.0.1/30`, `fdfe:dcba:9876::1/126`), `Xray TUN` (`FrierenXrayTUN`, `172.29.1.1/30`, `fdfe:dcba:9878::1/126`), `Sing-box` (`FrierenSingBox`, `172.30.0.1/30`, `fdfe:dcba:9877::1/126`).
    - В `core/tun/tun_windows.go` добавлена очистка старых IP перед `netsh set address`, удаление IPv4/IPv6-адресов при `cleanupPlatformTun` и проверка `interfaceHasIP` для идемпотентности.
