# FrierenVPN — Monochrome Cosmic & Motion Redesign Changelog

Полное описание редизайна, оптимизаций производительности и доработок UX на **Windows** и **Android**.

---

## 1. Визуальная система и единая тёмная OLED-палитра

- Полностью удалена светлая тема (`FrierenTheme.light()`) и переключатели темы из `AppBar` и `SettingsScreen` — приложение зафиксировано в `ThemeMode.dark` ([`app/lib/app/theme/frieren_theme.dart`](app/lib/app/theme/frieren_theme.dart), [`app/lib/main.dart`](app/lib/main.dart), [`app/lib/features/settings/settings_screen.dart`](app/lib/features/settings/settings_screen.dart)).
- Вместо сине-неоновой палитры внедрён высококонтрастный нейтральный монохром (`R == G == B`, без перекоса в синий оттенок на Android/AMOLED):
  - Фон: `#000000`, карточки: `#0D0D0D`, вторичные поверхности: `#141414`, рамки: `#2B2B2B`, текст: `#FFFFFF` / `#949494`.
  - Статусные акценты строго ограничены: `#FFFFFF` (активный щит / основной акцент), `#D6C7B2` (шампань-титан для подключения и >150ms пинга), `#47C983` (`livePulse` — только для 6px LED-точек, галочки активного узла и пинга `<150ms`), `#E53945` (`mimicCrimson` — ошибки и удаление).
- Глобально отключён прямоугольный `focusColor` (`Colors.transparent`) и унифицированы скругления диалогов, карточек, снэкбаров и кнопок.

---

## 2. Motion-движок и ключевые анимации

- **[`app/lib/app/theme/frieren_motion.dart`](app/lib/app/theme/frieren_motion.dart)** — общие кривые (`easeOutCrisp`, `easeOutExpo`, `easeInOutMorph`, `easeOutExit`), физические пружины (`snappySpring`, `gentleSpring`) и `FrierenMotion.resolve(...)` с поддержкой системного `disableAnimationsOf`.
- **Ч/Б стартовая заставка `LaunchStarburstOverlay` + `IntroWarpStarsPainter`** ([`app/lib/main.dart`](app/lib/main.dart)):
  - Плавная последовательность «Lunar Eclipse» в чистом ч/б (`2700 ms`, `Curves.easeInOutCubic` / `easeInOutSine`, клик пропускает интро): тонкие концентрические кольца, мягкая звёздная пыль, плавный выход монохромной иконки (`ColorFiltered`) и вордмарки `FrierenVPN`.
  - Добавлена задержка `90 ms` после первого кадра, чтобы прогрев шейдеров и открытие окна на Windows не «съедали» старт анимации.
  - Исправлен расчёт хвоста частиц (`clamp(0.0, travel)`) и `SizedBox.expand`, устранявший `Invalid argument(s): 8.0`.
- **Космический фон и живые виджеты** ([`app/lib/app/widgets/cosmic_backdrop.dart`](app/lib/app/widgets/cosmic_backdrop.dart), [`app/lib/app/widgets/motion_primitives.dart`](app/lib/app/widgets/motion_primitives.dart)):
  - `CosmicManaStage`: двухслойный монохромный космос с параллаксом курсора и затемнённой планетой с лунным горизонтом.
  - `ManaShieldReactor`: орбитальный реактор подключения с ударной волной при коннекте и чисто чёрным `#000000` щитом на белом круге.
  - `LiveRoutePipeline`: живая схема маршрута (`Устройство -> TUN/Proxy -> Сервер -> Сеть`) с анимацией потока.
  - `SolairScrubberDock`: нижний док-бар со шкалой и плавным бегунком навигации.
  - `CosmicTrafficWave`: живой осциллограф скорости RX/TX.
  - `RadialTelemetryRing`: кольцевой индикатор в «Мониторе» смягчён до `850 ms` с кривой `Curves.easeInOutCubic`.
  - `KineticRollText`: переведён на стабильное отображение с `FontFeature.tabularFigures()` без вертикальных скачков при тиках таймера/скорости.
  - Переключение заголовка в `AppBar` использует `AnimatedSwitcher` с `Interval(0.45, 1.0)` + `ClipRect`, исключающий наложение старого и нового текста друг на друга.

---

## 3. Свои скруглённые меню без «квадратных» артефактов

- В [`app/lib/app/widgets/motion_primitives.dart`](app/lib/app/widgets/motion_primitives.dart) реализованы `showFrierenMenu<T>` и `FrierenMenuItem<T>` (`_FrierenAnchoredMenuRoute`):
  - Скруглённый контейнер `14px`, белая полупрозрачная рамка (`alpha 0.26`), `ClipRRect`, анимация появления `190 ms`, пункты с `InkWell(borderRadius: BorderRadius.circular(10))` и `focusColor: Colors.transparent`.
- На `showFrierenMenu` переведены все выпадающие и контекстные меню, чтобы полностью исключить встроенные квадратные рамки автофокуса/ховера Material:
  - [`app/lib/features/settings/settings_screen.dart`](app/lib/features/settings/settings_screen.dart) (`_DropdownRow` — выбор языка, IPv6, типа и отображения пинга);
  - [`app/lib/features/subscriptions/widgets/subscription_actions_menu.dart`](app/lib/features/subscriptions/widgets/subscription_actions_menu.dart) (`SubscriptionActionsMenu` — копирование, обновление, Telegram, сайт, удаление);
  - [`app/lib/features/routing/routing_screen.dart`](app/lib/features/routing/routing_screen.dart) (выбор типа правила и действия в диалоге добавления).

---

## 4. Компоновка Windows и Android, UX-доработки

- **Окно Windows по умолчанию** ([`app/lib/main.dart`](app/lib/main.dart), [`app/windows/runner/main.cpp`](app/windows/runner/main.cpp)): размер увеличен до `1160×760` (`minimumSize: 440×620`), а левая панель в [`app/lib/features/home/home_screen.dart`](app/lib/features/home/home_screen.dart) уплотнена так, чтобы блок подключения, спидометр, маршрутизация и импорт помещались без обрезания.
- **Шапка подписки на главном экране** ([`app/lib/features/home/home_screen.dart`](app/lib/features/home/home_screen.dart), [`app/lib/features/subscriptions/widgets/subscription_actions_menu.dart`](app/lib/features/subscriptions/widgets/subscription_actions_menu.dart)):
  - Карточка `_ActiveSubSummaryCard` перенесена из левой колонки прямо над списком серверов каждой подписки.
  - Слева от названия добавлена стрелка сворачивания/разворачивания списка серверов (`AnimatedRotation` + `AnimatedSize`).
  - Скрыта избыточная плашка количества серверов (`17 серв.`), чтобы название подписки не обрезалось.
  - Иконки действий (`Telegram`, `Сайт`, `Пинг`, `Обновить`, `⋮`) заменены на компактные `26×26` `InkWell`-кнопки с шагом `2px` — внешний вид на Android и Windows стал идентичным.
- **Быстрый импорт подписки**:
  - На главной странице под карточкой маршрутизации добавлен отдельный подписанный блок **«Добавить подписку» / «Add subscription»** с кнопками `Из буфера` и `Ввести URL` ([`app/lib/app/l10n/app_strings.dart`](app/lib/app/l10n/app_strings.dart), [`app/lib/features/home/home_screen.dart`](app/lib/features/home/home_screen.dart)) — доступен и на ПК, и на Android даже при уже добавленной подписке.
  - Кнопка `Из буфера` и кнопки пинга в тулбаре справа получили тёмную полунепрозрачную подложку (`0xDC101010`) с белой рамкой, чтобы не сливаться с планетой на фоне.

---

## 5. Android-уведомление в шторке (с учётом системной темы)

- Убрана кислотно-сине-зелёная палитра (`#6F87FF`, `#7B93FF`, `#4ADE9A`) в пользу минималистичного монохрома с поддержкой системной светлой и тёмной темы:
  - [`app/android/app/src/main/res/values/colors.xml`](app/android/app/src/main/res/values/colors.xml) — светлая системная тема (`#F5F5F7` / `#111115` / `#228B56` / `#C62828`);
  - [`app/android/app/src/main/res/values-night/colors.xml`](app/android/app/src/main/res/values-night/colors.xml) — тёмная системная тема (`#121216` / `#FFFFFF` / `#47C983` / `#E53945`);
  - [`app/android/app/src/main/res/layout/notification_frieren_compact.xml`](app/android/app/src/main/res/layout/notification_frieren_compact.xml) и [`app/android/app/src/main/res/layout/notification_frieren_expanded.xml`](app/android/app/src/main/res/layout/notification_frieren_expanded.xml);
  - [`app/android/app/src/main/kotlin/vpn/frieren/app/FrierenVpnService.kt`](app/android/app/src/main/kotlin/vpn/frieren/app/FrierenVpnService.kt) — цвета берутся из ресурсов `R.color.*`, утончена рамка аватара (`3f`).

---

## 6. Оптимизация памяти и перерисовок (CPU / GPU / RAM)

- [`app/lib/app/widgets/cosmic_backdrop.dart`](app/lib/app/widgets/cosmic_backdrop.dart):
  - Статичные звёзды и кэшированная планета (`_CachedPlanetHorizonPainter` в отдельном `RepaintBoundary`, перерисовывается только при resize/смене состояния, параллакс через GPU `Transform.translate` и `ValueNotifier<Offset>`).
  - Убраны постоянные аллокации `Paint` и `ui.Gradient` в `paint()`.
  - `CosmicTrafficWave` перерисовывается только при обновлении входящего/исходящего трафика.
- [`app/lib/app/widgets/motion_primitives.dart`](app/lib/app/widgets/motion_primitives.dart):
  - `SpotlightPerspectiveCard` не создаёт `TweenAnimationBuilder<Matrix4>` и offscreen-слои `ClipRRect`, пока карточка не находится под курсором.
  - Повторное использование статических `Paint` в `_ManaReactorPainter`, `_RadialArcPainter`, `_RouteCablePainter`.
- [`app/lib/main.dart`](app/lib/main.dart):
  - Ленивая инициализация вкладок `_visitedTabs` в `IndexedStack` — скрытые экраны не создаются до первого перехода на них.
  - Восстановлен стандартный `imageCache` и увеличен `cacheWidth` спрайтов (`* 4`) для сохранения высокой резкости изображений.
- [`app/lib/features/routing/routing_screen.dart`](app/lib/features/routing/routing_screen.dart):
  - Отложенная загрузка списка установленных приложений (`_appsLoaded`) — загружается только при открытии вкладки Per-App.

---

## 7. Прочие обновлённые модули и тесты

- [`app/lib/features/diagnostics/diagnostics_screen.dart`](app/lib/features/diagnostics/diagnostics_screen.dart) — экран-контейнер «Монитор» с `MotionSegmentedBar` (Статистика / Логи).
- [`app/lib/features/diagnostics/stats_screen.dart`](app/lib/features/diagnostics/stats_screen.dart) и [`app/lib/features/diagnostics/logs_screen.dart`](app/lib/features/diagnostics/logs_screen.dart) — адаптация под монохромную палитру и новые виджеты.
- [`app/lib/features/about/about_screen.dart`](app/lib/features/about/about_screen.dart) и [`app/lib/features/about/app_update_service.dart`](app/lib/features/about/app_update_service.dart) — экран «О программе» (таблица версий App/Xray/TUN, HWID, устройство, URL-схемы, ссылки Telegram/сайта `https://download.frieren.lol`, `Third-Party Licenses` + карточка проверки обновлений с заделом под `https://updates.frieren.lol` и зеркала) и кнопка `(i)` в шапке `AppBar` с бейджем обновлений.
- [`core/types/types.go`](core/types/types.go), [`core/ipc/server.go`](core/ipc/server.go), [`core/cmd/mobile/mobile.go`](core/cmd/mobile/mobile.go) — добавлены `tun_version` (Windows/Linux/macOS/Android) и `os_info` в `CoreVersionInfo`.
- **Поддержка Linux и macOS + единый релиз-пайплайн:**
  - [`core/tun/tun_linux.go`](core/tun/tun_linux.go), [`core/tun/tun_darwin.go`](core/tun/tun_darwin.go), [`core/tun/tun_helpers.go`](core/tun/tun_helpers.go), [`core/tun/tun_other.go`](core/tun/tun_other.go) + [`core/sysproxy/sysproxy_linux.go`](core/sysproxy/sysproxy_linux.go), [`core/sysproxy/sysproxy_darwin.go`](core/sysproxy/sysproxy_darwin.go) — настройка TUN (`ip`/`ifconfig` + bypass маршруты + split-route `0/1` и `128/1`) и системного прокси (`gsettings`/`networksetup`).
  - [`app/lib/core_bridge/vpn_backend.dart`](app/lib/core_bridge/vpn_backend.dart), [`app/lib/core_bridge/windows_backend.dart`](app/lib/core_bridge/windows_backend.dart), [`app/lib/main.dart`](app/lib/main.dart), [`app/lib/app/providers.dart`](app/lib/app/providers.dart), [`app/lib/features/home/home_screen.dart`](app/lib/features/home/home_screen.dart), [`app/lib/features/routing/routing_screen.dart`](app/lib/features/routing/routing_screen.dart) — универсальный десктопный IPC-клиент (включая macOS `.app/Contents/Resources/core/frieren-service` и Linux `core/frieren-service`), трей, `TUN/Proxy` переключатель и Per-App процессы (`ps -eo comm=`).
  - [`.gitea/workflows/release-build.yml`](.gitea/workflows/release-build.yml), [`scripts/generate_release_manifest.py`](scripts/generate_release_manifest.py), [`scripts/sync_mirror.sh`](scripts/sync_mirror.sh), [`installer/windows/frieren_vpn.iss`](installer/windows/frieren_vpn.iss) — однокнопочная сборка нативных установщиков для всех 4 ОС: Windows (Inno Setup `.exe`), Android (`.apk`), Linux (`.deb`), macOS (`.dmg`), версия `1.0.0-beta` (`1.0.0 beta`), генерация `versions.json`/`mirrors.json` с SHA-256 и выгрузка на `updates.frieren.lol`, плюс скрипт автосинхронизации для зеркал.
  - Переименование клиента в **FrierenVPN App** по всему интерфейсу Windows/Android/Linux/macOS (`pubspec.yaml` `1.0.0-beta+1`, заголовок окна, трей, шторка Android, `Runner.rc`, настройки, лицензии), с сохранением `FrierenVPN` / `@FrierenVPN_bot` для самого сервиса.
  - Портал [`site/`](site/) (`https://download.frieren.lol`) в едином Monochrome Obsidian стиле с canvas-физикой (`CosmicManaBackdrop`, `ManaShieldReactor`, спрайты Фрирен), автоопределением ОС, скрытой взвешенной маршрутизацией по зеркалам, локальными шрифтами `.woff2`, `RU/EN` переключателем и готовым Docker-стеком (`Dockerfile`, `docker-compose.yml` с Caddy авто-HTTPS, `deploy/nginx.conf`, `deploy/DEPLOY_RU.md`).
- [`app/lib/features/home/widgets/frieren_mascot_card.dart`](app/lib/features/home/widgets/frieren_mascot_card.dart), [`app/lib/app/widgets/process_banner.dart`](app/lib/app/widgets/process_banner.dart), [`app/lib/features/promo/promo_service.dart`](app/lib/features/promo/promo_service.dart), [`app/lib/features/subscriptions/subscriptions_screen.dart`](app/lib/features/subscriptions/subscriptions_screen.dart) — рестайлинг карточек, левая стрелка `ExpansionTile`, повышенная чёткость спрайтов.
- [`app/test/frieren_theme_test.dart`](app/test/frieren_theme_test.dart) — расширен до **14** unit/widget-тестов (включая `AboutScreen`, сравнение pre-release версий `1.0.0 > 1.0.0-beta` и мок-проверку `versions.json`/`mirrors.json` для Linux & macOS).

---

## 8. Верификация

Прогнано после финальных правок:
- `go test -count=1 ./...` + `go vet` + кросс-сборка `GOOS=linux GOARCH=amd64` и `GOOS=darwin GOARCH=arm64` (в [`core/`](core/)): код возврата `0`.
- `flutter analyze --no-fatal-infos` (в [`app/`](app/)): код возврата `0` (ошибок и предупреждений нет, 25 info-уведомлений SDK `deprecated_member_use`).
- `flutter test -r expanded` (в [`app/`](app/)): **14/14** тестов успешно пройдены.
- `node --check` для `site/js/app.js` и `site/js/cosmic-engine.js`, плюс браузерная проверка [`site/`](site/) на десктопе (`1440×900`) и мобильной ширине (`390×844`).
