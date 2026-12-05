# FrierenVPN Client (`frieren_app`)

Кроссплатформенный VPN/Xray-клиент (аналог Happ) в тематике **Frieren: Beyond Journey's End** со светлой и тёмной темой, поддержкой подписок и ссылок (`vless`, `vmess`, `trojan`, `ss`, `hy2`, `socks`, `JSON`, `frierenvpn://`, `happ://`).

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
