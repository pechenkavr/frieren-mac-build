# FrierenVPN Client (`frieren_app`)

Кроссплатформенный VPN/Xray-клиент (полный аналог Happ) в тематике **Frieren: Beyond Journey's End** со светлой и тёмной темой, поддержкой любых подписок и ссылок (`vless`, `vmess`, `trojan`, `ss`, `hy2`, `socks`, `JSON`, `frierenvpn://`, `happ://`).

## Требования для сборки
- **Go 1.23+** и `gomobile` (`go install golang.org/x/mobile/cmd/gomobile@latest && gomobile init`)
- **Flutter 3.24+** (Dart 3.4+)
- **Android SDK / NDK** (для Android)
- **Visual Studio 2022 (Desktop C++ workload)** + **InnoSetup 6** (для Windows)

## Быстрый старт сборки

1. **Скачать Geo-базы** в `assets/geo/`:
   - `geosite.dat` и `geoip.dat` из [Loyalsoldier/v2ray-rules-dat](https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest) (или обновить позже прямо из настроек приложения).
2. **Собрать Go-ядро** (`libfrierencore.aar` для Android и `frieren-service.exe` для Windows):
   ```powershell
   .\scripts\build_core.ps1 -All
   ```
3. **Инициализировать Flutter-платформы и собрать клиент** (внутри `frieren_app/app`):
   ```powershell
   flutter pub get
   flutter create --platforms=android,windows .
   ```
   > Примечание: в `app/android/app/build.gradle(.kts)` добавьте `implementation files("libs/libfrierencore.aar")` в `dependencies {}`.
4. **Запуск на Windows в режиме разработки**:
   - В отдельном окне от имени администратора:
     ```powershell
     .\core\build\frieren-service.exe -console
     ```
   - Запустить Flutter UI:
     ```powershell
     flutter run -d windows
     ```
5. **Сборка релизного APK / Windows-инсталлятора**:
   ```powershell
   flutter build apk --release
   flutter build windows --release
   ```
   Затем скомпилируйте `installer/windows/frieren_vpn.iss` в InnoSetup.
