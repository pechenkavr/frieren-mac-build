# FrierenVPN App (`frieren_app`)

Open-source cross-platform VPN client for Windows, Android, macOS, and Linux built with Flutter and Go (`Xray-core` + `sing-box`). Supports universal proxy links and subscriptions (`VLESS`, `VMess`, `Trojan`, `Shadowsocks`, `Hysteria2`, `WireGuard`, `SOCKS`, `HTTP`, `JSON`, `frierenvpn://`, `happ://`) from any provider.

Кроссплатформенный открытый VPN-клиент (Windows, Android, macOS, Linux) в монохромной OLED-тематике **FrierenVPN**, поддерживающий подписки и ссылки любых провайдеров.

- **Website:** https://download.frieren.lol / https://site.frieren.lol
- **License:** [MIT License](LICENSE)

---

## Code Signing Policy

Free code signing provided by [SignPath.io](https://signpath.io), certificate by [SignPath Foundation](https://signpath.org).

- **Committers & Reviewers:** Project maintainers (`@pechenkavr` and FrierenVPN core maintainers). All changes are reviewed before release tags are created.
- **Approvers:** Project owners (`@pechenkavr`) responsible for approving official release signing requests.
- **Build & Signing Process:** All official Windows releases are built directly from tagged commits on GitHub-hosted runners (`.github/workflows/build-windows.yml`) and submitted to SignPath for Authenticode signing.

## Privacy Policy

FrierenVPN App is a local open-source network client. This program will **not** transfer any user information or traffic telemetry to other networked systems unless specifically requested by the user (for example, connecting to a user-configured proxy server, refreshing a user-added subscription URL, or checking for application updates).

- Zero analytics SDKs, zero tracking, zero traffic logging.
- All configuration, subscriptions, and routing rules are stored locally on the user's device.
- Full privacy policy: https://site.frieren.lol/privacy

---

## Требования для сборки
- **Go 1.26+** и `gomobile` (`go install golang.org/x/mobile/cmd/gomobile@latest && gomobile init`)
- **Flutter 3.24+** (Dart 3.4+)
- **Android SDK / NDK** (для Android; сборка ядра 16KB page-aligned для Android 15–17)
- **Visual Studio 2022 (Desktop C++ workload)** + **InnoSetup 6** (для Windows)

## Быстрый старт сборки

1. **Скачать Geo-базы** (опционально; также можно скачать прямо из приложения):
   - Поместите `geosite.dat` и `geoip.dat` в `assets/geo/` или обновите в разделе маршрутизации/настройках (живой прогресс скачивания отображается в верхнем баннере).
2. **Собрать Go-ядро** (`libfrierencore.aar` для Android и `frieren-service.exe` для Windows):
   ```powershell
   .\scripts\build_core.ps1 -All
   ```
   Для тестирования на Android-эмуляторе (`x86_64`) добавьте `-IncludeEmulator`:
   ```powershell
   .\scripts\build_core.ps1 -Android -IncludeEmulator
   ```
3. **Установить зависимости Flutter** (из `frieren_app/app`):
   ```powershell
   flutter pub get
   ```
   > Примечание: Android Gradle-конфигурация (`app/android/*.gradle.kts`, подключение `libs/libfrierencore.aar`, ресурсы и манифест) уже настроена в репозитории.
4. **Запуск на Windows в режиме разработки**:
   - В отдельном окне от имени администратора:
     ```powershell
     .\core\build\frieren-service.exe -console
     ```
   - Запустить Flutter UI:
     ```powershell
     flutter run -d windows
     ```
5. **Запуск / сборка на Android**:
   ```powershell
   flutter run -d <device_id>
   flutter build apk --debug
   flutter build apk --release
   ```
6. **Сборка Windows-релиза**:
   ```powershell
   flutter build windows --release
   ```
   Затем скомпилируйте `installer/windows/frieren_vpn.iss` в InnoSetup.
