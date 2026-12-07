# FrierenVPN — Полная инструкция по пушу, сборке, деплою и релизу (актуально для `1.0.36`)

Документ описывает всю инфраструктуру проекта, порядок обновления версий, команды для `git`, CI/CD-пайплайны на Gitea и GitHub, постоянную подпись Android APK, выкладку сайта и перечень ключевых изменений вплоть до `1.0.36`.

---

## 1. Репозитории и окружение

На диске находятся два независимых git-репозитория:

| Локальная папка | Назначение | Remotes |
|---|---|---|
| `c:\Frieren VPN project\frieren_app` | Клиент (Flutter), ядро (Go + Xray + tun2socks), установщики, CI-воркфлоу | `origin` -> `https://git.nokotan.ru/FrierenVPN/frieren-apps.git` (Gitea)<br>`github` -> `https://github.com/pechenkavr/frieren-mac-build.git` (GitHub, **Public**) |
| `c:\Frieren VPN project\frieren_app_site` | Лендинг загрузки (`download.frieren.lol`), Nginx-конфиг, Caddyfile, Dockerfile | `origin` -> `https://git.nokotan.ru/FrierenVPN/frieren-app-site.git` (Gitea) |

> **Важно про GitHub-репозиторий (`frieren-mac-build`):**
> Репозиторий на GitHub должен оставаться **Public**, чтобы сборка на раннерах `macos-latest` (ARM64) и `windows-latest` не блокировалась платным лимитом приватного биллинга.

---

## 2. Инфраструктура сервера обновлений и сайта

- **Сервер:** `media.frieren.lol`, SSH-порт **`10000`**, пользователь **`root`**
- **Домены (прописаны в `deploy/Caddyfile`):**
  - `https://download.frieren.lol` -> проксирует на Docker-контейнер `frieren-web:80`
  - `https://updates.frieren.lol/` -> `302` редирект на `https://download.frieren.lol`, пути `/updates/*` -> `frieren-web:80`
- **Контейнер `frieren-web` (`docker-compose.yml`):**
  - Каталог на сервере: `/opt/frieren-app-site`
  - Слушает: `127.0.0.1:18080:80`
  - Примонтированный том с релизами: `/var/www/frieren-updates/updates` -> `/usr/share/nginx/html/updates`
- **Постоянный Android release keystore (вне веб-корня и вне Git):**
  - Хранится на сервере по пути `/root/.frieren-signing/frieren-release.jks` (`chmod 600`) вместе с `/root/.frieren-signing/keystore.env`.
  - Если его ещё нет, Gitea Actions создаёт его автоматически при первой сборке через `keytool` (срок действия 100 лет, PKCS12), а затем использует на всех последующих версиях.
  - Альтернативно поддерживаются явные секреты CI: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEYSTORE_ALIAS`, `ANDROID_KEY_PASSWORD` или локальный `app/android/key.properties`.
- **Кэширование в Nginx (`deploy/nginx.conf`):**
  - `/updates/versions.json` и `/updates/mirrors.json`: `Cache-Control: no-store, max-age=0`, CORS `*`
  - `/updates/files/*`: `Accept-Ranges: bytes`, `Cache-Control: no-cache, must-revalidate`, CORS `*`
  - `/assets/*`: `Cache-Control: public, max-age=604800`
  - Остальные файлы сайта (`/css/styles.css`, `/js/app.js`, `/index.html`): отдаются напрямую из образа `frieren-web`

---

## 3. Где зашита версия и что менять при новом релизе

Перед выпуском нового патча обновите версию и **монотонно растущий `build_number` (>= 100)** в **7 файлах `frieren_app`** (и при желании fallback в `frieren_app_site`):

1. `frieren_app/app/pubspec.yaml` -> `version: X.Y.Z+B` (сейчас `1.0.36+100`)
2. `frieren_app/app/lib/features/about/app_update_service.dart` -> `appVersion = 'X.Y.Z'`, `appBuild = B`, `appVersionDisplay = 'X.Y.Z ($appBuild)'`
3. `frieren_app/installer/windows/frieren_vpn.iss` -> `#define MyAppVersion "X.Y.Z"`
4. `frieren_app/scripts/publish_windows.ps1` -> `[string]$Version = "X.Y.Z"`, `[int]$BuildNumber = B`
5. `frieren_app/.gitea/workflows/release-build.yml` -> `inputs.version.default` и `inputs.build_number.default` *(при сборке по тегу автоматически берётся `$((100 + github.run_number))`)*
6. `frieren_app/.github/workflows/build-macos.yml` -> `inputs.version.default` и `inputs.build_number.default`
7. `frieren_app/.github/workflows/build-windows.yml` -> `inputs.version.default` и `inputs.build_number.default`
8. *(Опционально, как fallback при недоступности манифеста)* `frieren_app_site/js/app.js` -> строка `version: latestVer || rel?.version || 'X.Y.Z'`

---

## 4. Локальные проверки перед пушем

### Проверка Go-ядра (`core`)
```powershell
cd "c:\Frieren VPN project\frieren_app\core"
go vet ./...
go test -count=1 ./...

# Кросс-проверка сборки под Linux и macOS
$env:GOOS="linux"; $env:GOARCH="amd64"; go build ./cmd/service ./engine ./tun ./configbuilder
$env:GOOS="darwin"; $env:GOARCH="arm64"; go build ./cmd/service ./engine ./tun ./configbuilder
Remove-Item Env:GOOS, Env:GOARCH

# Сборка Windows-сервиса без консольного окна
go build -ldflags="-s -w -H=windowsgui" -o build\frieren-service.exe ./cmd/service
```
*(Примечание: в изолированной песочнице без сети loopback TCP в `net.Listen` может быть запрещён — автотесты `ipc` написаны на `net.Pipe()`, поэтому проходят и в песочнице.)*

### Проверка Flutter и Gradle (`app`)
```powershell
cd "c:\Frieren VPN project\frieren_app\app"
flutter --suppress-analytics analyze --no-pub --no-fatal-infos
flutter --suppress-analytics test --no-pub

# Проверка конфигурации Gradle (если установлен Android Studio JBR)
cd "c:\Frieren VPN project\frieren_app\app\android"
$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
.\gradlew.bat --no-daemon help
```

### Проверка сайта (`frieren_app_site`)
```powershell
cd "c:\Frieren VPN project\frieren_app_site"
node preview-server.js
# Открыть http://127.0.0.1:4173 в DevTools на 360x800 и 390x844
```

---

## 5. Как работает CI/CD и как правильно собирать и публиковать релиз

### Как устроена публикация в `versions.json`
Все сборочные воркфлоу вызывают `scripts/generate_release_manifest.py`. Скрипт:
1. Скачивает текущий `versions.json` с сервера `media.frieren.lol:10000` (`/var/www/frieren-updates/updates/versions.json`).
2. Добавляет/обновляет артефакт **только своей платформы**, сохраняя записи остальных ОС нетронутыми.
3. Обновляет `latest.<os>` на новую версию **только после того, как бинарник реально залит** на сервер.

### Карта воркфлоу и секретов

| Платформа | Где запускается | Воркфлоу | Триггеры | Необходимые Secrets |
|---|---|---|---|---|
| **Android (`.apk`) + Linux (`.deb`)** | Gitea Actions (`prunner-ubuntu`) | `frieren_app/.gitea/workflows/release-build.yml` | Тег `v*` или `workflow_dispatch` | `UPDATES_SSH_KEY` *(опц.: `ANDROID_KEYSTORE_*`, `UPDATES_HOST/PORT/USER/PATH`)* |
| **macOS Universal (`.dmg`)** | GitHub Actions (`macos-latest`) | `frieren_app/.github/workflows/build-macos.yml` | Тег `v*` или `workflow_dispatch` | `UPDATES_SSH_KEY` *(опц.: `UPDATES_HOST/PORT/USER/PATH`)* |
| **Windows x64 (`.exe`)** | GitHub Actions (`windows-latest`) | `frieren_app/.github/workflows/build-windows.yml` | Тег `v*` или `workflow_dispatch` | `UPDATES_SSH_KEY` *(опц.: `UPDATES_HOST/PORT/USER/PATH`)* |
| **Сайт `download.frieren.lol`** | Gitea Actions (`prunner-ubuntu`) | `frieren_app_site/.gitea/workflows/docker-publish.yml` | Push в `main` или `workflow_dispatch` | `DOCKER_USER`, `DOCKER_PASSWORD` *(опц.: `DEPLOY_SSH_KEY`)* |

> **Важно:** обычный `git push origin main` / `git push github main` в `frieren_app` **НЕ запускает** релизные сборки! Релизные воркфлоу запускаются либо **пушем тега `vX.Y.Z`**, либо **вручную через `Run workflow` (`workflow_dispatch`)**.

### Сценарий выкатки кода и релиза

#### Вариант A — Через тег (все 4 ОС стартуют автоматически)
```powershell
cd "c:\Frieren VPN project\frieren_app"
git add -A
git commit -m "release: vX.Y.Z"
git push origin main
git push github main

git tag vX.Y.Z
git push origin vX.Y.Z
git push github vX.Y.Z
```
*(В Gitea при сборке тегом `EFFECTIVE_BUILD_NUM` автоматически считается как `$((100 + github.run_number))`, чтобы `versionCode` на Android всегда рос монотонно.)*

#### Вариант Б — Ручной запуск (`Run workflow`) после `git push`
1. Запушить коммит в **оба** remote:
   ```powershell
   cd "c:\Frieren VPN project\frieren_app"
   git add -A
   git commit -m "chore: release X.Y.Z"
   git push origin main
   git push github main
   ```
2. В **Gitea** (`git.nokotan.ru/FrierenVPN/frieren-apps` -> Actions -> `Release Build & Publish (Android + Linux)`) нажать **Run workflow** с нужными `version` и `build_number`.
3. В **GitHub** (`github.com/pechenkavr/frieren-mac-build` -> Actions) запустить **`Build & Publish macOS Universal (.dmg)`** и/или **`Build & Publish Windows Installer (.exe)`** (или собрать Windows локально).

#### Локальная сборка и публикация Windows-установщика
Требуются Go, Flutter, Inno Setup 6 (`ISCC.exe`) и доступ по SSH к `media.frieren.lol:10000`:
```powershell
cd "c:\Frieren VPN project\frieren_app"
.\scripts\publish_windows.ps1 -Version "X.Y.Z" -BuildNumber B
```

---

## 6. Деплой сайта (`frieren_app_site`)

1. Закоммитить и запушить изменения в Gitea:
   ```powershell
   cd "c:\Frieren VPN project\frieren_app_site"
   git add -A
   git commit -m "update site"
   git push origin main
   ```
2. Дождаться завершения **`Build & Push Docker Image`** на `git.nokotan.ru/FrierenVPN/frieren-app-site/actions`.
3. Обновить контейнер на сервере **без `git pull`** (на сервере нет сохранённого пароля к Gitea, а файлы сайта уже запечены в Docker-образ):
   ```powershell
   ssh -p 10000 root@media.frieren.lol "cd /opt/frieren-app-site && docker compose pull && docker compose up -d"
   ```

---

## 7. Проверка после деплоя

```powershell
# Манифест версий для всех платформ
curl.exe -s https://updates.frieren.lol/updates/versions.json

# Проверка обновления статики сайта
curl.exe -sI https://download.frieren.lol/css/styles.css

# Проверка размеров/заголовков установщиков (пример)
curl.exe -sI https://updates.frieren.lol/updates/files/android/1.0.36/FrierenVPN-App-1.0.36.apk
curl.exe -sI https://updates.frieren.lol/updates/files/windows/1.0.36/FrierenVPN-App-Setup-1.0.36-x64.exe
```

---

## 8. Типичные предупреждения в CI (безвредные)

1. **Gitea Actions (`Setup Go`):** `Warning: Failed to restore: getCacheEntry failed: connect ETIMEDOUT 172.18.0.2:40373` -> job-контейнер не видит кэш-сервер `act_runner`, зависимости скачиваются заново и сборка проходит штатно (можно убрать таймаут через `cache: false` у `setup-go@v5`).
2. **GitHub Actions (macOS):**
   - `Please contact the plugin maintainers to request Swift Package Manager adoption` (`window_manager`) — предупреждение Flutter о будущей миграции с CocoaPods на SPM.
   - `ld: warning: search path '...MetalToolchain.../Metal.xctoolchain/usr/lib/swift/macosx' not found` — особенность облачного образа Xcode на GitHub VM; линковщик пропускает её без ущерба для `.dmg`.
   - Жёлтый notice в Summary о `Node.js 20 is deprecated` (`actions/cache@v4`, `actions/checkout@v4`, `setup-go@v5`, `upload-artifact@v4`).
   - Ошибка `The job was not acquired by Runner of type hosted` / `capacity constraints` — временная перегрузка облачных macOS ARM64 раннеров самого GitHub в пиковые часы; решается повторным `Re-run all jobs`.

---

## 9. Полная сводка изменений (от `1.0.1` до `1.0.36`, build `100`)

### Android-слой (`app/android/` + `core/cmd/mobile/`)
- **Постоянная release-подпись APK (`1.0.36+100`):**
  - В `build.gradle.kts` добавлен `signingConfigs.release` (читает `ANDROID_KEYSTORE_*` или `key.properties`).
  - В `.gitea/workflows/release-build.yml` настроен постоянный keystore на `media.frieren.lol` (`/root/.frieren-signing/frieren-release.jks`), чтобы все сборки начиная с `1.0.36` ставились обновлением поверх без удаления. *(Старые билды `<= 1.0.35`, подписанные случайным debug-ключом, нужно удалить один последний раз перед установкой `1.0.36`.)*
- **Иконки и уведомления (`FrierenVpnService.kt`):**
  - Заменены стандартные PNG Flutter во всех `mipmap-*` на иконку `app_icon.jpg`, добавлена адаптивная иконка (`mipmap-anydpi-v26` + `drawable-nodpi/ic_launcher_foreground.png`).
  - Исправлен вылет при отключении: в Go передаётся `pfd?.detachFd()` вместо общего `.fd` (устранён `SIGABRT` от `fdsan`), `ACTION_STOP` / `onRevoke` / `onDestroy` выполняются последовательно в `tunnelExecutor` с `opGeneration`, `EventSink` защищены `runCatching`, добавлен `Mobile.clearCallback()`, а `protectSocket` срабатывает только при активном туннеле (`isTunnelActive`).
  - Кнопка `⇄ Сервер` в шторке открывает `MainActivity` (`FLAG_ACTIVITY_SINGLE_TOP | FLAG_ACTIVITY_CLEAR_TOP`) вместо слепого переключения в фоне.
- **Работа по мобильной сети (4G/LTE & 464XLAT):**
  - Добавлен нативный `HostResolver` (`MainActivity.kt` + `FrierenVpnService.kt` -> `mobile.go` -> `ping.go` & `engine.go`), резолвящий домены через системный `InetAddress.getAllByName` (с приоритетом IPv4 через `clatd`) в обход операторских блокировок UDP/53 и DoH.
  - TUN MTU в `Builder` снижен с `1500` до `1280` для исключения фрагментации UDP/QUIC поверх LTE/464XLAT.
  - В `android_backend.dart` для Android выставлены `concurrency: 6`, `timeout_ms: 8500` и синхронизированы `start()` / `stop()` / `restart()`.

### Go Core (`core/`)
- **Надёжный пинг и протоколы (`ping.go`, `builder.go`, `parser.go`):**
  - Параллельный `preResolveHosts` (нативный коллбэк Android -> системный DNS -> `8.8.8.8:53`/`77.88.8.8:53`/`1.1.1.1:53` -> прямой HTTPS DoH на `8.8.8.8:443`/`1.1.1.1:443`).
  - Подстановка пред-резолвленных IP в пинг-конфигах для **всех протоколов** (Hysteria2, VLESS, Trojan, VMess, Shadowsocks) с сохранением `serverName`/`Host`, плюс включение `finalmask.quicParams.disablePathMTUDiscovery = true` для Hysteria2 QUIC на LTE и последовательная изолированная перепроверка упавших Hysteria2-узлов.
  - Расширен парсер `parser.go`: `hysteria://` наравне с `hy2://`, port-hopping (`host:20000-30000` / `?mport=...` -> `udphop`), `wireguard://` / `wg://`, `allowInsecure=true/yes`, транспорты `h2`/`http`, `tcp` с `headerType=http`, `quic`, очистка устаревших `kcpSettings.header`/`seed` под Xray v26, улучшенный `ss://` (включая SS-2022), `decodeRemark` с сохранением `+`.
- **Чистое переключение серверов без таймаутов (`engine.go`, `tun_windows.go`, `t2s_safe.go`):**
  - Защита владения `tunFD` (`tunFDAdopted`), пауза `220ms` при горячем перезапуске, `ipconfig /flushdns` при настройке и очистке TUN на Windows.
- **Скрытие консольных окон на Windows (`core/ipc/` и скрипты сборки):**
  - Добавлены `cmd_windows.go` (`HideWindow: true`, `CREATE_NO_WINDOW`) и `cmd_other.go` для дочернего `frieren-service.exe -ping`.
  - В `publish_windows.ps1`, `build_core.ps1` и `build-windows.yml` добавлен `-ldflags="-s -w -H=windowsgui"`.

### Flutter UI и оптимизация батареи (`app/lib/`)
- **Экономия заряда (телефоны и ноутбуки):**
  - `loglevel` Xray снижен с `"info"` до `"warning"` в `builder.go`.
  - Вечные 60/120 FPS анимации (`CosmicManaStage`, `LiveRoutePipeline`, `ManaShieldReactor`, `FrierenMascotHero`, `_LevitatingThroneHero`) остановлены в стационарных состояниях `idle`/`connected` и работают только при активных переходах; секундомер в `HomeScreen` вынесен в `ValueListenableBuilder<Duration>`.
  - `statsLoop` в `engine.go` переведён на `2s` / `4s`, `STATS_THROTTLE_MS` в Android-уведомлении поднят до `3000ms` с пропуском фоновых обновлений при выключенном экране.
- **GeoIP / GeoSite и вёрстка (`routing_screen.dart`, `updater.go`, `android_backend.dart`, `providers.dart`):**
  - Карточка статуса GeoIP / GeoSite в `RoutingScreen` адаптирована через `LayoutBuilder` для узких экранов (`< 520px`).
  - Отключена лишняя перекачка гео-баз при добавлении сторонней подписки или обновлении уже добавленной подписки, если валидные `geoip.dat` и `geosite.dat` уже лежат на диске.
- **FakeDNS и переключения (`app_database.dart`, `providers.dart`, `home_screen.dart`):**
  - Миграция БД `v2 -> v3` и отключение `fake_dns_enabled = 0` по умолчанию (без мёртвых `198.18.x.x` в кэше при смене сервера).
  - Смена сервера «на лету» идёт через `_backend.restart()` с защитой `_busy`.

### Веб-сайт (`frieren_app_site/`)
- Адаптив мобильной вёрстки (`0` элементов шире `360px`/`390px`), пер-платформенный выбор последнего релиза в `app.js`, cache-busting загрузок.
