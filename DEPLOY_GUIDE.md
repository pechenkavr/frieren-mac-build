# FrierenVPN — Полная инструкция по пушу, сборке, деплою и релизу (актуально для `1.0.2`)

Документ описывает всю инфраструктуру проекта, порядок обновления версий, команды для `git`, CI/CD-пайплайны на Gitea и GitHub, выкладку сайта и перечень ключевых изменений.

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
- **Кэширование в Nginx (`deploy/nginx.conf`):**
  - `/updates/versions.json` и `/updates/mirrors.json`: `Cache-Control: no-store, max-age=0`, CORS `*`
  - `/updates/files/*`: `Accept-Ranges: bytes`, `Cache-Control: no-cache, must-revalidate`, CORS `*`
  - `/assets/*`: `Cache-Control: public, max-age=604800`
  - Остальные файлы сайта (`/css/styles.css`, `/js/app.js`, `/index.html`): отдаются напрямую из образа `frieren-web`

---

## 3. Где зашита версия и что менять при новом релизе

Перед выпуском нового патча (например, `1.0.3`, build `4`) обновите версию в **7 файлах `frieren_app`** (и при желании fallback в `frieren_app_site`):

1. `frieren_app/app/pubspec.yaml` -> `version: X.Y.Z+B`
2. `frieren_app/app/lib/features/about/app_update_service.dart` -> `appVersion = 'X.Y.Z'`, `appBuild = B`, `appVersionDisplay = 'X.Y.Z ($appBuild)'`
3. `frieren_app/installer/windows/frieren_vpn.iss` -> `#define MyAppVersion "X.Y.Z"`
4. `frieren_app/scripts/publish_windows.ps1` -> `[string]$Version = "X.Y.Z"`, `[int]$BuildNumber = B`
5. `frieren_app/.gitea/workflows/release-build.yml` -> `inputs.version.default` и `inputs.build_number.default`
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

# Сборка Windows-сервиса
go build -ldflags="-s -w" -o build\frieren-service.exe ./cmd/service
```
*(Примечание: в изолированной песочнице без сети loopback TCP в `net.Listen` может быть запрещён — автотесты `ipc` написаны на `net.Pipe()`, поэтому проходят и в песочнице.)*

### Проверка Flutter-приложения (`app`)
```powershell
cd "c:\Frieren VPN project\frieren_app\app"
flutter --suppress-analytics analyze --no-pub --no-fatal-infos
flutter --suppress-analytics test --no-pub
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

Поэтому на сайте для Windows уже может отображаться `1.0.2`, пока macOS или Android ещё собираются — это штатное поведение.

### Карта воркфлоу и секретов

| Платформа | Где запускается | Воркфлоу | Триггеры | Необходимые Secrets |
|---|---|---|---|---|
| **Android (`.apk`) + Linux (`.deb`)** | Gitea Actions (`prunner-ubuntu`) | `frieren_app/.gitea/workflows/release-build.yml` | Тег `v*` или `workflow_dispatch` | `UPDATES_SSH_KEY` *(опц.: `UPDATES_HOST`, `UPDATES_PORT`, `UPDATES_USER`, `UPDATES_PATH`)* |
| **macOS Universal (`.dmg`)** | GitHub Actions (`macos-latest`) | `frieren_app/.github/workflows/build-macos.yml` | Тег `v*` или `workflow_dispatch` | `UPDATES_SSH_KEY` *(опц.: `UPDATES_HOST`, `UPDATES_PORT`, `UPDATES_USER`, `UPDATES_PATH`)* |
| **Windows x64 (`.exe`)** | GitHub Actions (`windows-latest`) | `frieren_app/.github/workflows/build-windows.yml` | Тег `v*` или `workflow_dispatch` | `UPDATES_SSH_KEY` *(опц.: `UPDATES_HOST`, `UPDATES_PORT`, `UPDATES_USER`, `UPDATES_PATH`)* |
| **Сайт `download.frieren.lol`** | Gitea Actions (`prunner-ubuntu`) | `frieren_app_site/.gitea/workflows/docker-publish.yml` | Push в `main` или `workflow_dispatch` | `DOCKER_USER`, `DOCKER_PASSWORD` *(опц.: `DEPLOY_SSH_KEY`)* |

> **Важно:** обычный `git push origin main` / `git push github main` в `frieren_app` **НЕ запускает** релизные сборки! Релизные воркфлоу запускаются либо **пушем тега `vX.Y.Z`**, либо **вручную через `Run workflow` (`workflow_dispatch`)**.

### Полный сценарий выкатки кода и релиза

#### Вариант A — Через тег (самый надёжный: все 4 ОС стартуют автоматически с нужной версией)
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
*(Если в `workflow_dispatch` не передан `build_number`, при сборке по тегу подставится `${{ github.run_number }}`. Если нужен строго заданный `build_number`, лучше запускать через `Run workflow`.)*

#### Вариант Б — Ручной запуск (`Run workflow`) после `git push`
1. Сначала обязательно запушить код в **оба** remote:
   ```powershell
   cd "c:\Frieren VPN project\frieren_app"
   git add -A
   git commit -m "chore: bump version to X.Y.Z"
   git push origin main
   git push github main
   ```
2. В **Gitea** (`git.nokotan.ru/FrierenVPN/frieren-apps` -> Actions -> `Release Build & Publish (Android + Linux)`) нажать **Run workflow**, убедиться что `version = X.Y.Z`, `build_number = B`, запустить.
3. В **GitHub** (`github.com/pechenkavr/frieren-mac-build` -> Actions):
   - Запустить **`Build & Publish macOS Universal (.dmg)`** с `version = X.Y.Z`, `build_number = B`.
   - Запустить **`Build & Publish Windows Installer (.exe)`** с `version = X.Y.Z`, `build_number = B` (или собрать Windows локально скриптом ниже).

#### Локальная сборка и публикация Windows-установщика (альтернатива GitHub Actions)
Требуются установленные Go, Flutter, Inno Setup 6 (`ISCC.exe`) и доступ по SSH к `media.frieren.lol:10000`:
```powershell
cd "c:\Frieren VPN project\frieren_app"
.\scripts\publish_windows.ps1 -Version "X.Y.Z" -BuildNumber B
```
*(Если используется отдельный ключ — добавить `-SshKey "путь_к_ключу"`, иначе SSH возьмёт ключ по умолчанию или попросит авторизацию.)*

---

## 6. Деплой сайта (`frieren_app_site`)

1. Закоммитить и запушить изменения в Gitea:
   ```powershell
   cd "c:\Frieren VPN project\frieren_app_site"
   git add -A
   git commit -m "update site"
   git push origin main
   ```
2. Дождаться завершения воркфлоу **`Build & Push Docker Image`** на `git.nokotan.ru/FrierenVPN/frieren-app-site/actions` (он пушит свежий `images.docker.nokotan.ru/frieren/frieren-app-site:latest`).
3. Если секрет `DEPLOY_SSH_KEY` в Gitea не настроен или не обновляет контейнер автоматически, подтянуть новый образ на сервере **без `git pull`** (так как на сервере не сохранены credentials к Gitea, а файлы сайта уже внутри Docker-образа):
   ```powershell
   ssh -p 10000 root@media.frieren.lol "cd /opt/frieren-app-site && docker compose pull && docker compose up -d"
   ```
   *(Кстати, в `.gitea/workflows/docker-publish.yml` на 48-й строке при необходимости можно убрать `git pull --ff-only &&`, оставив только `docker compose pull && docker compose up -d`, чтобы автоматический деплой тоже не спотыкался о пароль `git.nokotan.ru`.)*

---

## 7. Как проверить после деплоя, что всё действительно обновилось

```powershell
# 1) Проверить манифест обновлений (какая версия и какие файлы отдаются для каждой ОС)
curl.exe -s https://updates.frieren.lol/updates/versions.json

# 2) Проверить свежесть CSS на сайте (Last-Modified и Content-Length)
curl.exe -sI https://download.frieren.lol/css/styles.css

# 3) Проверить заголовки и размер конкретного бинарника (пример для Windows / macOS)
curl.exe -sI https://updates.frieren.lol/updates/files/windows/1.0.2/FrierenVPN-App-Setup-1.0.2-x64.exe
curl.exe -sI https://updates.frieren.lol/updates/files/macos/1.0.2/FrierenVPN-App-1.0.2.dmg
```
> **Кэш браузера:** при проверке сайта на телефоне или ПК после обновления контейнера используйте жёсткую перезагрузку или вкладку инкогнито (иначе браузер может держать старый `styles.css` по ETag/локальному кэшу).

---

## 8. Типичные предупреждения в CI (которые можно смело игнорировать)

1. **Gitea Actions (`Setup Go`):**
   ```text
   Warning: Failed to restore: getCacheEntry failed: connect ETIMEDOUT 172.18.0.2:40373
   Cache is not found
   ```
   Job-контейнер не достучался до локального кэш-сервера `act_runner`. Шаг не падает и просто скачивает Go/зависимости с нуля. Чтобы убрать секундную задержку ожидания таймаута, достаточно добавить `cache: false` в шаг `actions/setup-go@v5`.
2. **GitHub Actions (macOS):**
   - `Please contact the plugin maintainers to request Swift Package Manager adoption` (`window_manager`) — напоминание Flutter о будущем переходе с CocoaPods на SPM; сейчас собирается штатно.
   - `ld: warning: search path '...MetalToolchain.../Metal.xctoolchain/usr/lib/swift/macosx' not found` — особенность облачного образа Xcode на GitHub VM; линкер пропускает этот путь без ущерба для `.app` и `.dmg`.
   - Жёлтое уведомление внизу Summary о `Node.js 20 is deprecated` (`actions/cache@v4`, `actions/checkout@v4`, `setup-go@v5`, `upload-artifact@v4`) — информационное предупреждение GitHub.

---

## 9. Полная сводка изменений (вплоть до `1.0.2`, build `3`)

### Go Core (`core/`)
- `core/tun/t2s_safe.go`:
  - Инициализация `tun2socks` переведена на безопасный путь без `log.Fatalf` (`os.Exit`).
  - При ошибке `fdbased.Open` переданный `tunFD` закрывается явно и безопасно.
- `core/engine/engine.go`:
  - Защита владения `tunFD` (`tunFDAdopted` defer): при раннем отказе запуска Xray до передачи FD в `tun2socks` открытый дескриптор не утекает.
  - При переключении серверов (когда `e.inst != nil` или туннель активен) добавлена явная остановка предыдущего инстанса + пауза `220ms`, чтобы WinTUN / NLA / сокеты успели корректно освободиться до нового старта.
  - Реализована корректная отмена активного запуска (`cancelActiveStart`).
- `core/tun/tun_windows.go`:
  - Устойчивое сохранение/очистка маршрутов при некорректном завершении, установка DNS `172.29.0.2` внутрь TUN-подсети, а также принудительный сброс системного DNS (`ipconfig /flushdns`) как при поднятии маршрутов, так и при остановке туннеля.
- `core/ipc/server.go` и `core/cmd/service/main.go`:
  - Неблокирующая диспетчеризация RPC-команд, graceful shutdown (`core.shutdown`), сторожевой таймер `-parent-pid`, гарантирующий очистку маршрутов/прокси при закрытии UI.

### Android-слой (`app/android/`)
- **Иконки приложения:** сгенерированы PNG-иконки для `mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png` из `app/assets/icons/app_icon.jpg` (вместо стандартного синего логотипа Flutter), добавлена адаптивная иконка (`mipmap-anydpi-v26/ic_launcher.xml`, `ic_launcher_round.xml`, `drawable-nodpi/ic_launcher_foreground.png`, фон `#FFFFFF` в `values/colors.xml` и `values-night/colors.xml`), прописан `android:roundIcon` в `AndroidManifest.xml`.
- **Исправление вылета при отключении (`FrierenVpnService.kt`):**
  - В Go теперь передаётся `pfd?.detachFd()` (полная передача владения FD в Go `fdbased`), Kotlin больше не хранит `ParcelFileDescriptor` и не делает двойного `close()`, что устранило `SIGABRT` от Android `fdsan`.
  - `ACTION_STOP`, `onRevoke()`, `onDestroy()` выполняют `Mobile.stopVPN()` в последовательном `tunnelExecutor` вместо главного потока UI, защищены счётчиком поколений `opGeneration`.
  - Отправка событий в Flutter (`stateSink`/`statsSink`/`logSink`/`progressSink`) обёрнута в `runCatching`.
- **Кнопка `⇄ Сервер` в уведомлении:** больше не переключает серверы вслепую в фоне — вместо `ACTION_NEXT_SERVER` открывает `MainActivity` с флагами `FLAG_ACTIVITY_SINGLE_TOP | FLAG_ACTIVITY_CLEAR_TOP`.
- **`MainActivity.kt` & `android_backend.dart`:** `start()`, `stop()`, `restart()` синхронизированы через поток состояний `_stateCtrl` (включая корректное ожидание остановки + `250ms` паузу перед повторным запуском).

### Flutter-приложение (`app/lib/`)
- `data/db/app_database.dart`:
  - Отключён `FakeDNS` по умолчанию (`fake_dns_enabled DEFAULT 0`) и добавлена миграция БД `v2 -> v3`, сбрасывающая `fake_dns_enabled = 0` на уже установленных клиентах (исключает зависания по таймауту на мёртвых `198.18.0.0/15` после переключения сервера; при желании включается вручную в настройках).
- `app/providers.dart` и `features/home/home_screen.dart`:
  - При смене сервера «на лету» (`isAlreadyRunning == true`) вызывается `_backend.restart(startReq)` вместо `start()`.
  - Защита от повторных нажатий во время переключения (`_busy` guard) и возможность отменить зависшее подключение прямо во время `connecting`.
- Метаданные версии обновлены до **`1.0.2` (`build 3`)**.

### Windows-установщик (`installer/windows/frieren_vpn.iss`)
- `DisableDirPage=auto`, запуск установленного клиента через `shellexec` (`postinstall`), `PrepareToInstall` перед обновлением останавливает старый `frieren-service.exe`, версия по умолчанию обновлена до `1.0.2`.

### Веб-сайт (`frieren_app_site/`)
- `js/app.js`: пер-платформенный выбор последнего доступного релиза и артефакта (`latest[platform]`), корректное отображение размеров, fallback версии обновлён до `'1.0.2'`.
- `css/styles.css`: устранён горизонтальный скролл и выход элементов за границы мобильного вьюпорта (`html`, `body`, `.page-shell`, `width: 100%` для `#cosmicBackdrop`, `min-width: 0` для grid-элементов, компактная шапка/кнопки/pipeline на `< 640px`, проверено на `360x800` и `390x844` — `0` выходящих за пределы экрана элементов).
