# FrierenVPN — Полная инструкция по пушу, сборке, деплою и релизу (актуально для `1.0.55+264`)

Документ описывает актуальную архитектуру серверов (Edge Web VPS + Media/Data VPS через SSH-туннель), порядок обновления версий, правила `git push` без конфликта тегов, CI/CD-пайплайны на Gitea и GitHub, подпись Android APK и Windows (SignPath.io), сборку macOS/Windows/Linux, выкладку сайта и сводку изменений вплоть до `1.0.55`.

---

## 1. Репозитории и окружение

На диске находятся три независимых git-репозитория:

| Локальная папка | Назначение | Remotes |
|---|---|---|
| `c:\Frieren VPN project\frieren_app` | Клиент (Flutter), ядро (Go + Xray + tun2socks), установщики, CI-воркфлоу | `origin` -> `https://git.nokotan.ru/FrierenVPN/frieren-apps.git` (Gitea)<br>`github` -> `https://github.com/pechenkavr/frieren-mac-build.git` (GitHub, **Public**) |
| `c:\Frieren VPN project\frieren_app_site` | Лендинг загрузки (`download.frieren.lol`), Nginx-конфиг, Dockerfile | `origin` -> `https://git.nokotan.ru/FrierenVPN/frieren-app-site.git` (Gitea) |
| `c:\Frieren VPN project\frieren_main_site` | Главный сайт, BFF-кабинет и выдача подписок (`site.frieren.lol`, работает в prod на Молдове) | `origin` -> `https://git.nokotan.ru/FrierenVPN/frieren-main-site.git` (Gitea) |

> **Важно про GitHub-репозиторий (`frieren-mac-build`):**
> Репозиторий на GitHub должен оставаться **Public**, чтобы сборка на раннерах `macos-15-intel` и `windows-latest` не блокировалась лимитом приватного биллинга.

---

## 2. Двухсерверная инфраструктура (Edge VPS + Media/Data VPS)

Чтобы веб-домены находились на DMCA-ignored/абузоустойчивом фронте, а тяжёлые файлы релизов, БД, бот и ключи подписи оставались на сервере хранения, используется разделение на 2 сервера, связанных зашифрованным `autossh`-туннелем:

### Сервер 1 — Web Edge VPS (`root@aasc`, IP `91.229.239.216`)
- **ОС и ресурсы:** Debian 13, 1 vCPU, 1.5 GB RAM (+ `/swapfile` 2 GB), 10 GB SSD.
- **Фаервол UFW:** открыты только `OpenSSH`, `80/tcp`, `443/tcp`.
- **Cloudflare DNS:** для `download.frieren.lol` и `updates.frieren.lol` — A-запись `91.229.239.216`, режим **Proxied** (оранжевое облако), SSL/TLS в режиме **Full**.
- **Системный Nginx + Certbot (`/etc/nginx/sites-available/frieren-web`):**
  - `https://download.frieren.lol` -> проксирует статику сайта на локальный Docker-контейнер `frieren-app-site` (`127.0.0.1:18080`).
  - `https://download.frieren.lol/updates/*` и `https://updates.frieren.lol/updates/*` -> проксируют через SSH-туннель на `127.0.0.1:18081` (Nginx на Media-сервере).
  - `https://updates.frieren.lol/` -> `302` редирект на `https://download.frieren.lol`.
- **Постоянный туннель `frieren-tunnel.service` (`autossh`, ключ `/root/.ssh/id_old_db` -> `root@48.102.37.161:10000`):**
  - `-L 127.0.0.1:18081:127.0.0.1:18080` (раздача `/var/www/frieren-updates/updates` с Media-сервера в Финляндии; старый IP `31.77.151.250` заблокирован)
  - Основные бэкенд-сервисы (`FrierenDB`, `frieren_payments`, `frieren_xui`, `tg_sell_bot`, `adm_panel_frieren`) работают в Docker на Германии (`51.195.109.154`, `/opt/frieren`)

### Сервер 2 — Media & Updates VPS (`media.frieren.lol`, IP `48.102.37.161`, SSH порт `10000`)
- **Хранилище релизов (`/var/www/frieren-updates/updates`):** сюда CI из `frieren-apps` продолжает заливать установщики и `versions.json`, поэтому 10 GB диск Edge VPS не забивается.
- **Локальный Nginx (`/etc/nginx/conf.d/frieren-updates-local.conf`):** слушает строго `127.0.0.1:18080` (снаружи не торчит), отдаёт `/updates/versions.json` и `/updates/mirrors.json` с `Cache-Control: no-store, max-age=0` + CORS `*`, а `/updates/files/*` с `Accept-Ranges: bytes` и `Cache-Control: no-cache, must-revalidate`.
- **Постоянный Android release keystore (вне веб-корня и вне Git):**
  - Хранится по пути `/root/.frieren-signing/frieren-release.jks` (`chmod 600`) вместе с `/root/.frieren-signing/keystore.env`.
  - Все сборки начиная с `1.0.36` подписываются этим ключом (`v1 + v2 + v3`), чтобы обновления на Android устанавливались поверх установленного приложения.

---

## 3. Где зашита версия и что менять при новом релизе

Начиная с `1.0.38`, `FrierenAppMeta` читает версию и номер сборки из `--dart-define=FRIEREN_APP_VERSION` и `--dart-define=FRIEREN_APP_BUILD`, которые автоматически прокидывают все CI-воркфлоу при сборке по тегу `vX.Y.Z` или ручному запуску. При ручной/локальной сборке без `--dart-define` используются fallback-значения из кода.

Перед выпуском нового патча обновите:

1. `frieren_app/app/pubspec.yaml` -> `version: X.Y.Z+B` (сейчас `1.0.55+264`)
2. `frieren_app/app/lib/features/about/app_update_service.dart` -> fallback `defaultValue: 'X.Y.Z'` и `defaultValue: B` в `FrierenAppMeta`
3. `frieren_app/.gitea/workflows/release-build.yml`, `.github/workflows/build-macos.yml`, `.github/workflows/build-windows.yml` -> при сборке тегом `vX.Y.Z` все три воркфлоу автоматически парсят `build_number` из `app/pubspec.yaml` (`version: X.Y.Z+B`, fallback `250`); при ручном `workflow_dispatch` можно передать `version` и `build_number` явно
4. *(При локальной Windows-сборке)* `frieren_app/scripts/publish_windows.ps1` и `frieren_app/installer/windows/frieren_vpn.iss` — передавать `-Version "X.Y.Z" -BuildNumber B` и убедиться, что в `core/build/` лежат `wintun.dll` и `sing-box.exe` (в CI `build-windows.yml` скачивает `sing-box v1.14.12` автоматически)
5. *(Опционально, как fallback при недоступности `versions.json`)* `frieren_app_site/js/app.js` -> `FALLBACK_MANIFEST`

---

## 4. Локальные проверки перед пушем

### Проверка Go-ядра (`core`)
```powershell
cd "c:\Frieren VPN project\frieren_app\core"
go vet ./...
go test -count=1 ./...

# Кросс-проверка сборки под Linux и macOS
$env:GOOS="linux"; $env:GOARCH="amd64"; go build ./...
$env:GOOS="darwin"; $env:GOARCH="arm64"; go build ./...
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

## 5. Как работает CI/CD и как правильно пушить

### Как устроена публикация в `versions.json`
Все сборочные воркфлоу вызывают `scripts/generate_release_manifest.py --keep-last 24`. Скрипт:
1. Скачивает текущий `versions.json` с Media-сервера (`48.102.37.161:10000`, `/var/www/frieren-updates/updates/versions.json`).
2. Добавляет/обновляет артефакт **только своей платформы**, сохраняя записи остальных ОС нетронутыми.
3. Обновляет `latest.<os>` на новую версию **только после того, как бинарник реально залит** на сервер.
4. На сайте `app.js` дополнительно ищет последний релиз с валидным артефактом (`size > 0`) для каждой платформы, поэтому если на новую версию собраны Android/Windows/Linux, а macOS ещё нет, карточка macOS всё равно отдаст последнюю рабочую `.dmg`.

### Карта воркфлоу и секретов

| Платформа | Где запускается | Воркфлоу | Триггеры | Необходимые Secrets |
|---|---|---|---|---|
| **Android `arm64-v8a` (`.apk`) + Linux x64 (`.deb`, + `sing-box v1.14.12`)** | Gitea Actions (`prunner-ubuntu`) | `frieren_app/.gitea/workflows/release-build.yml` | Тег `v*` или `workflow_dispatch` | `UPDATES_SSH_KEY` *(опц.: `ANDROID_KEYSTORE_*`, `UPDATES_HOST/PORT/USER/PATH`)* |
| **macOS Universal (`.dmg`, + `sing-box v1.14.12`)** | GitHub Actions (`macos-15-intel`) | `frieren_app/.github/workflows/build-macos.yml` | Тег `v*` или `workflow_dispatch` | `UPDATES_SSH_KEY` *(опц.: `UPDATES_HOST/PORT/USER/PATH`)* |
| **Windows x64 (`.exe`, + `sing-box v1.14.12`)** | GitHub Actions (`windows-latest`) | `frieren_app/.github/workflows/build-windows.yml` | Тег `v*` или `workflow_dispatch` | `UPDATES_SSH_KEY` *(опц.: `SIGNPATH_API_TOKEN`, `SIGNPATH_ORG_ID`, `SIGNPATH_PROJECT_SLUG`, `SIGNPATH_POLICY_SLUG`, `UPDATES_HOST/PORT/USER/PATH`)* |
| **Сайт `download.frieren.lol`** | Gitea Actions (`prunner-ubuntu`) | `frieren_app_site/.gitea/workflows/docker-publish.yml` | Push в `main` или `workflow_dispatch` | `DOCKER_USER`, `DOCKER_PASSWORD` *(опц.: `DEPLOY_SSH_KEY`, `DEPLOY_HOST/PORT/USER`, `SITE_DIR`)* |

> **Критичные правила `git push` для `frieren_app`:**
> 1. Обычный `git push origin main` / `git push github main` **НЕ запускает** релизные сборки! Релизные воркфлоу запускаются пушем тега `vX.Y.Z` или вручную через `Run workflow` (`workflow_dispatch`).
> 2. **НИКОГДА не используйте `git push origin --tags`**, если раньше локально передвигал теги или какой-то старый тег уже есть на remote: Git выдаст `rejected (already exists)` на старый тег. Пушьте **только конкретную ветку и новый тег**: `git push origin main vX.Y.Z` и `git push github main vX.Y.Z`.

### Вариант A — Релиз через тег (все 4 ОС стартуют автоматически)
```powershell
cd "c:\Frieren VPN project\frieren_app"
git add -A
git commit -m "release: vX.Y.Z"
git tag vX.Y.Z
git push origin main vX.Y.Z
git push github main vX.Y.Z
```
*(В CI при сборке тегом `EFFECTIVE_BUILD_NUM` автоматически берётся из `+B` в `app/pubspec.yaml`, поэтому перед созданием тега всегда инкрементируйте build number в `pubspec.yaml`.)*

### Вариант Б — Обычный пуш доков/кода без нового релиза
```powershell
cd "c:\Frieren VPN project\frieren_app"
git add -A
git commit -m "docs: update deploy guide"
git push origin main
git push github main
```
Если после такого пуша нужно перезапустить сборку вручную без нового тега:
1. В **Gitea** (`git.nokotan.ru/FrierenVPN/frieren-apps` -> Actions -> `Release Build & Publish (Android + Linux)`) нажать **Run workflow** (с нужными `version` и `build_number`, причём `build_number` для Android должен быть строго больше предыдущего установленного — сейчас `264`).
2. В **GitHub** (`github.com/pechenkavr/frieren-mac-build` -> Actions) запустить **`Build & Publish macOS Universal (.dmg)`** и/или **`Build & Publish Windows Installer (.exe)`**.

### Локальная сборка и публикация Windows-установщика
Требуются Go, Flutter, Inno Setup 6 (`ISCC.exe`) и доступ по SSH к Media-серверу (`48.102.37.161:10000`):
```powershell
cd "c:\Frieren VPN project\frieren_app"
.\scripts\publish_windows.ps1 -Version "X.Y.Z" -BuildNumber B -HostIp "48.102.37.161" -Port 10000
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
2. На Edge-сервере (`91.229.239.216`) контейнер `frieren-web` обновляется из Docker-образа `images.docker.nokotan.ru/frieren/frieren-app-site:latest`:
   ```bash
   ssh root@91.229.239.216 "cd /opt/frieren-app-site && docker compose pull && docker compose up -d"
   ```
   *(Подробная схема Edge VPS + `autossh`-туннеля описана в `frieren_app_site/deploy/DEPLOY_RU.md`.)*

---

## 7. Проверка после деплоя и диагностики

```powershell
# Манифест версий для всех платформ (через Cloudflare -> Edge Nginx -> туннель -> Media)
curl.exe -s https://updates.frieren.lol/updates/versions.json

# Проверка отдачи сайта
curl.exe -sI https://download.frieren.lol/css/styles.css

# Проверка установщиков (пример)
curl.exe -sI https://updates.frieren.lol/updates/files/android/1.0.55/FrierenVPN-App-1.0.55.apk
```

На Edge-сервере (`root@91.229.239.216`) проверка туннеля и локальных апстримов:
```bash
systemctl status frieren-tunnel --no-pager -n 15
curl -I http://127.0.0.1:18080/          # контейнер frieren-app-site
curl -I http://127.0.0.1:18081/updates/versions.json  # media через SSH-туннель
```

---

## 8. Типичные предупреждения в CI и особенности платформ

1. **Gitea Actions (`Setup Go`):** `Warning: Failed to restore: getCacheEntry failed: connect ETIMEDOUT ...` -> job-контейнер не видит кэш-сервер `act_runner`, зависимости скачиваются заново и сборка проходит штатно.
2. **GitHub Actions (macOS):**
   - Используется раннер `macos-15-intel` (более стабильная доступность по сравнению с перегруженными ARM64-раннерами), а ключ кэша Flutter привязан к `${{ runner.arch }}` (`flutter-macos-${{ runner.arch }}-stable-v3`), чтобы избежать `Bad CPU type in executable`.
   - Приложение подписывается ad-hoc (`codesign --force --deep --sign -`). Если macOS показывает «Приложение повреждено / не удаётся проверить разработчика» из-за browser quarantine после скачивания, в терминале на Mac снимается атрибут: `xattr -cr "/Applications/FrierenVPN App.app"`.
3. **Android (Samsung One UI и др.):**
   - `build-android` подписывает APK явно с `--v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true` и проверяет через `zipalign -c -P 16 4` и `apksigner verify`.
   - Если на Samsung включён «Автоблокировщик» (Auto Blocker) или стоит старая сборка `<= 1.0.35` с другим ключом, пакет не обновится поверх без отключения блокировщика / удаления версии `<= 1.0.35`.

---

## 9. Сводка ключевых изменений по версиям

### `1.0.48` – `1.0.55` (build `257`–`264`)
- **Движок `Sing-box v1.14.12` и панель `[TUN ▾] | [Proxy]`:** упакован в Windows/macOS/Linux CI, все клиентские DNS-запросы в `Sing-box` идут через `remote` (`1.1.1.1:53` поверх `proxy`), `.ru`-трафик остаётся `direct`, ANSI-коды очищаются из логов.
- **Фикс утечки WinTUN в `Xray TUN` и разделение адаптеров (`v1.0.54`):** добавлен `core/engine/xray_tun_cleanup.go`, все 3 TUN-режима разведены по отдельным адаптерам и IPv4/IPv6 подсетям (`FrierenTUN`, `FrierenXrayTUN`, `FrierenSingBox`).
- **Android `arm64-v8a` only (`v1.0.49`):** `gomobile -target=android/arm64` + `abiFilters = ["arm64-v8a"]` уменьшили размер APK с ~189 МБ до ~55–65 МБ.
- **Подготовка подписи Windows (`SignPath.io`):** добавлены `LICENSE` (MIT), политики в `README.md` и шаг `signpath/github-action-submit-signing-request@v3` в `build-windows.yml`.
- **UI и диагностика:** экспорт логов в JSON, кнопка сброса настроек до дефолтных, фикс `SpotlightPerspectiveCard` (регрессионный тест `tunnel_mode_switch_test.dart`), `CREATE_NO_WINDOW` на Windows. Подробности всех релизов `v1.0.42`–`v1.0.55` см. в `PROJECT_DOCS.md`.

### `1.0.38` (build `201+`) — коммиты `000246d`, `b0c5d55`
- **Динамическая версия сборки:** `FrierenAppMeta` переведён на `String.fromEnvironment('FRIEREN_APP_VERSION')` и `int.fromEnvironment('FRIEREN_APP_BUILD')`, передаваемые всеми CI-воркфлоу и скриптами.
- **macOS (`build-macos.yml`):** переключение на `macos-15-intel`, ключ кэша Flutter с `${{ runner.arch }}` + проверка бинарника `dart`, генерация `AppIcon.icns` через `sips`, `com.apple.security.app-sandbox = false`, копирование бандла через `ditto` и `codesign --force --deep --sign -`.
- **UX и Android Quick Settings:** сохранение последнего активного сервера при обновлении подписки (не сбрасывает на первый узел); плитка быстрых настроек Android подключает последний включённый сервер.

### `1.0.37` — коммит `2cc2347`
- **Потоковый пинг:** результаты пинга появляются в списке серверов сразу по мере проверки каждого узла, без ожидания окончания всей пачки; исправлено «вечное» отображение процесса пинга на Android.
- **Android & Go mobile:** явная подпись `v1 + v2 + v3` + проверка `apksigner`, добавлена цель `android/amd64` в `gomobile bind` для совместимости на x86_64-устройствах/эмуляторах.
- **Сайт (`frieren_app_site`):** если для какой-то ОС нет артефакта в свежем релизе, `app.js` берёт последнюю валидную сборку для этой платформы (`size > 0`).

### `1.0.36` (build `100`) — коммиты `5c0627a`, `d948127`
- **Постоянный Android keystore** на `48.102.37.161:/root/.frieren-signing/frieren-release.jks`, фикс `fdsan`/`SIGABRT` при отключении (`detachFd()`), кнопка `⇄ Сервер` в шторке.
- **4G/LTE & 464XLAT:** нативный `HostResolver`, `TUN MTU = 1280`, `disablePathMTUDiscovery = true` для Hysteria2 QUIC, пред-резолв IP для всех протоколов, port-hopping (`udphop`), `wireguard://`.
- **Экономия батареи и тихий Windows-пинг:** `loglevel = "warning"`, остановка фоновых анимаций в стационарных состояниях, `STATS_THROTTLE_MS = 3000`, `HideWindow: true` / `-H=windowsgui`.
- **GeoIP/GeoSite и FakeDNS:** запрет повторной перекачки гео-баз при обновлении подписок, отключение `fake_dns_enabled` по умолчанию (`v2 -> v3`).
