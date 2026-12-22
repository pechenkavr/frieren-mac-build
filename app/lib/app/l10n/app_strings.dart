import 'package:flutter/material.dart';

/// Inherited scope providing instant RU/EN translations independent of OS locale delegates.
class FrierenLocaleScope extends InheritedWidget {
  final String lang;
  const FrierenLocaleScope({
    super.key,
    required this.lang,
    required super.child,
  });

  @override
  bool updateShouldNotify(FrierenLocaleScope oldWidget) => lang != oldWidget.lang;
}

/// Lightweight RU/EN localization helper wired to app_settings.locale.
class AppStrings {
  final String lang;
  const AppStrings(this.lang);

  bool get isEn => lang == 'en';

  static AppStrings of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<FrierenLocaleScope>();
    if (scope != null) {
      return AppStrings(scope.lang);
    }
    final code = Localizations.maybeLocaleOf(context)?.languageCode ?? 'ru';
    return AppStrings(code);
  }

  String get navHome => isEn ? 'Home' : 'Главная';
  String get navSubs => isEn ? 'Subscriptions' : 'Подписки';
  String get navRouting => isEn ? 'Routing' : 'Роутинг';
  String get navSettings => isEn ? 'Settings' : 'Настройки';
  String get navStats => isEn ? 'Statistics' : 'Статистика';
  String get navLogs => isEn ? 'Logs' : 'Логи';
  String get navMonitor => isEn ? 'Monitor' : 'Монитор';

  String get titleSubs => isEn ? 'Subscriptions & Servers' : 'Подписки и серверы';
  String get titleRouting => isEn ? 'Routing' : 'Маршрутизация';
  String get titleSettings => isEn ? 'Settings' : 'Настройки';
  String get titleStats => isEn ? 'Statistics' : 'Статистика';
  String get titleLogs => isEn ? 'Logs' : 'Логи';
  String get titleMonitor => isEn ? 'Diagnostics & Monitor' : 'Монитор и логи';

  String get connected => isEn ? 'Connected' : 'Подключено';
  String get connecting => isEn ? 'Connecting...' : 'Подключение...';
  String get disconnecting => isEn ? 'Disconnecting...' : 'Отключение...';
  String get disconnected => isEn ? 'Disconnected' : 'Отключено';
  String get addSubHint => isEn ? 'Add a subscription' : 'Добавьте подписку';
  String get mimicError => isEn
      ? 'Caught by a mimic! Check logs'
      : 'Попалась в мимика! Проверьте логи';

  String get serverNotSelected => isEn ? 'No server selected' : 'Сервер не выбран';
  String get importSubHint =>
      isEn ? 'Import a subscription' : 'Импортируйте подписку';
  String get modeLabel => isEn ? 'Mode:' : 'Режим:';
  String get download => isEn ? 'Download' : 'Скачивание';
  String get upload => isEn ? 'Upload' : 'Отдача';
  String get total => isEn ? 'Total' : 'Всего';
  String get routingAndApps =>
      isEn ? 'Routing & Apps' : 'Маршрутизация и приложения';
  String get quickImport => isEn ? 'Quick Import' : 'Быстрый импорт';
  String get fromClipboard => isEn ? 'Clipboard' : 'Из буфера';
  String get enterUrl => isEn ? 'Enter URL' : 'Ввести URL';
  String get add => isEn ? 'Add' : 'Добавить';
  String get searchServer => isEn ? 'Search server...' : 'Поиск сервера...';

  // Settings
  String get interfaceSettings =>
      isEn ? 'Interface Settings' : 'Настройки интерфейса';
  String get language => isEn ? 'Language' : 'Язык';
  String get theme => isEn ? 'Theme' : 'Тема';
  String get themeSystem => isEn ? 'System' : 'Системная';
  String get themeDark => isEn ? 'Dark' : 'Тёмная';
  String get themeLight => isEn ? 'Light' : 'Светлая';

  String get tunnelSettings => isEn ? 'Tunnel Settings' : 'Настройки туннеля';
  String get routingRules =>
      isEn ? 'Routing Rules' : 'Правила маршрутизации';
  String get perAppProxy =>
      isEn ? 'Per-App Proxy' : 'Настройки прокси для приложений';
  String get enableFragment =>
      isEn ? 'Enable Fragmentation' : 'Включить фрагментацию';
  String get enableMux => isEn ? 'Enable Multiplexer' : 'Включить мультиплексор';
  String get preferredIpType =>
      isEn ? 'Preferred IP Type' : 'Предпочитаемый тип IP';

  String get additionalSettings =>
      isEn ? 'Additional Settings' : 'Дополнительные настройки';
  String get pingType => isEn ? 'Ping Type' : 'Тип пинга';
  String get pingDisplay => isEn ? 'Ping Display' : 'Отображение пинга';
  String get pingOnLaunch => isEn ? 'Ping on Launch' : 'Пинговать при запуске';
  String get sniffingLabel =>
      isEn ? 'Sniffing (domain detection)' : 'Sniffing (определение домена)';
  String get sendHwid => isEn ? 'Send Device HWID' : 'Передавать HWID устройства';
  String get copyHwid => isEn ? 'Copy HWID' : 'Скопировать HWID';
  String get interceptHapp =>
      isEn ? 'Intercept happ:// links' : 'Перехватывать ссылки happ://';
  String get allowLan =>
      isEn ? 'Allow LAN Connections' : 'Разрешить подключения из LAN';

  String get otherSection => isEn ? 'Other' : 'Другое';
  String get updateGeo =>
      isEn ? 'Update GeoIP / GeoSite' : 'Обновить GeoIP / GeoSite';
  String get resetSettings => isEn ? 'Reset' : 'Сброс';
  String get aboutApp => isEn ? 'About' : 'О программе';
  String get appVersionLabel => isEn ? 'App version' : 'Версия программы';
  String get tunVersionLabel => isEn ? 'Tun version' : 'Версия Tun';
  String get deviceInfoLabel => isEn ? 'Device' : 'Об устройстве';
  String get telegramLabel => isEn ? 'Telegram' : 'Телеграм';
  String get botLabel => isEn ? 'Subscription bot' : 'Бот подписок';
  String get websiteLabel => isEn ? 'Downloads' : 'Скачивание';
  String get cabinetSiteLabel => isEn ? 'Personal account' : 'Личный кабинет';
  String get websiteSoon => isEn ? 'Coming soon' : 'Скоро';
  String get thirdPartyLicenses => 'Third-Party Licenses';
  String get showWord => isEn ? 'Show' : 'Показать';
  String get upToDateTitle => isEn
      ? 'You are using the latest version'
      : 'У вас установлена последняя версия';
  String get checkUpdatesBtn =>
      isEn ? 'Check for updates' : 'Проверить обновления';
  String get checkingUpdates =>
      isEn ? 'Checking mirrors...' : 'Проверка обновлений...';
  String updateAvailableTitle(String ver) => isEn
      ? 'Version $ver available'
      : 'Доступна новая версия $ver';
  String get downloadUpdateBtn =>
      isEn ? 'Download update' : 'Скачать обновление';
  String get updateMirrorsPending => isEn
      ? 'Release portal & mirrors are being prepared'
      : 'Портал релизов и зеркала подключаются';
  String get copiedValue => isEn ? 'Copied' : 'Скопировано';
  String get openAboutTooltip => isEn ? 'About FrierenVPN App' : 'О программе';
  String get urlSchemes => isEn ? 'Auto-import Links' : 'Ссылки автоимпорта';
  String get urlSchemesSubtitle => isEn
      ? 'Open links directly from browser & Telegram'
      : 'Открытие ссылок прямо из Telegram и браузера';
  String get version => isEn ? 'Version' : 'Версия';
  String get xrayCoreTitle => isEn ? 'Xray Core & Geo' : 'Ядро Xray и Geo-базы';
  String get xrayVersionLabel => isEn ? 'Xray-core' : 'Версия Xray-core';
  String get checkXrayUpdate =>
      isEn ? 'Check Xray-core updates' : 'Проверить обновление Xray';
  String get geoAssetsStatus =>
      isEn ? 'GeoIP & GeoSite databases' : 'Состояние GeoIP / GeoSite';
  String get geoAssetsReady => isEn ? 'Downloaded' : 'Загружены';
  String get geoAssetsMissing => isEn ? 'Not downloaded' : 'Не загружены';

  // Routing warnings & locks
  String get routingWarningTitle => isEn
      ? 'Advanced Users Only'
      : 'Раздел для продвинутых пользователей';
  String get routingWarningBody => isEn
      ? 'Editing or deleting rules imported from a subscription can break routing and VPN connectivity.'
      : 'Изменение или удаление правил, импортированных с подпиской, может нарушить работу VPN и маршрутизации.';
  String get unlockEditing =>
      isEn ? 'Unlock editing' : 'Разблокировать правки';
  String get lockEditing => isEn ? 'Lock editing' : 'Заблокировать правки';

  // Subscription actions menu
  String get copySubLink =>
      isEn ? 'Copy subscription link' : 'Скопировать ссылку';
  String get subLinkCopied =>
      isEn ? 'Subscription link copied' : 'Ссылка подписки скопирована';
  String get refreshSub =>
      isEn ? 'Refresh subscription' : 'Обновить подписку';
  String get deleteSub =>
      isEn ? 'Delete subscription' : 'Удалить подписку';
  String get deleteSubConfirmTitle =>
      isEn ? 'Delete subscription?' : 'Удалить подписку?';
  String deleteSubConfirmBody(String title) => isEn
      ? 'Subscription "$title", its servers, and its routing rules will be completely removed.'
      : 'Подписка «$title», все её серверы и правила маршрутизации будут удалены полностью.';
  String get cancel => isEn ? 'Cancel' : 'Отмена';
  String get deleteWord => isEn ? 'Delete' : 'Удалить';
  String get save => isEn ? 'Save' : 'Сохранить';

  // Home & Subscriptions
  String get connect => isEn ? 'Connect' : 'Подключиться';
  String get disconnect => isEn ? 'Disconnect' : 'Отключиться';
  String get noSubsAdded =>
      isEn ? 'No subscriptions added' : 'Нет добавленных подписок';
  String get noSubsAddedHint => isEn
      ? 'Click "Clipboard" or "Add" to import any subscription.'
      : 'Нажмите «Из буфера» или «Добавить» чтобы импортировать любую подписку.';
  String get noSubsYet => isEn ? 'No subscriptions yet' : 'Подписок пока нет';
  String get noSubsYetHint => isEn
      ? 'Paste any subscription link, key, or scan a QR code.'
      : 'Вставьте ссылку подписки, ключ или отсканируйте QR-код.';
  String get routingProfileOff =>
      isEn ? 'Routing profile • Per-App off' : 'Профиль правил • Per-App выкл.';
  String routingProfileMode(String mode) =>
      isEn ? 'Routing profile • Per-App: $mode' : 'Профиль правил • Per-App: $mode';
  String get importDialogTitle =>
      isEn ? 'Import subscription or key' : 'Импорт подписки или ключа';
  String get addSubDialogTitle =>
      isEn ? 'Add subscription or key' : 'Добавить подписку или ключ';
  String get addSubscriptionShort =>
      isEn ? 'Add subscription' : 'Добавить подписку';
  String get importSubClipboardHint => isEn
      ? 'Import subscription from clipboard'
      : 'Добавить подписку из буфера обмена';
  String get importWord => isEn ? 'Import' : 'Импортировать';
  String get clipboardEmpty =>
      isEn ? 'Clipboard is empty' : 'Буфер обмена пуст';
  String get pingAll => isEn ? 'Ping all' : 'Пинговать все';
  String get selectFastest =>
      isEn ? 'Select fastest' : 'Выбрать быстрейший';
  String get autoSelectBest =>
      isEn ? 'Auto-select best' : 'Автовыбор лучшего';
  String get searchSubOrCountry =>
      isEn ? 'Search server or country...' : 'Поиск сервера или страны...';
  String get urlOrUri => isEn ? 'Link / URI' : 'Ссылка / URI';
  String get qrCode => isEn ? 'QR Code' : 'QR-код';
  String get fileWord => isEn ? 'File' : 'Файл';
  String get unlimited => isEn ? 'Unlimited' : 'Безлимит';
  String get trafficLabel => isEn ? 'Traffic:' : 'Трафик:';
  String get serversShort => isEn ? 'srv.' : 'серв.';
  String usedTraffic(String val) =>
      isEn ? 'Used $val' : 'Использовано $val';
  String expiresOn(String date) =>
      isEn ? 'Expires: $date' : 'Истекает: $date';

  // Statistics
  String get statsServerSection => isEn ? 'Server' : 'Сервер';
  String get statsStartTime => isEn ? 'Start time' : 'Время начала';
  String get statsConnectionTime =>
      isEn ? 'Connection time' : 'Время подключения';
  String get statsLocalPorts => isEn ? 'Local ports' : 'Локальные порты';
  String get statsProxyThroughput =>
      isEn ? 'Proxy throughput' : 'Пропускная способность прокси';
  String get statsProxyUsage =>
      isEn ? 'Proxy data usage' : 'Использование данных через прокси';
  String get statsDirectUsage =>
      isEn ? 'Direct data usage' : 'Прямое использование данных';
  String get statsDownload => isEn ? 'Download' : 'Загрузка';
  String get statsUpload => isEn ? 'Upload' : 'Выгрузка';
  String get statsDirectDownload =>
      isEn ? 'Direct download' : 'Прямая загрузка';
  String get statsDirectUpload =>
      isEn ? 'Direct upload' : 'Прямая выгрузка';

  // Logs
  String get logsMain => isEn ? 'Main log' : 'Основной лог';
  String get logsCore => isEn ? 'Core log' : 'Лог ядра';
  String get logsTunnel => isEn ? 'Tunnel log' : 'Лог туннеля';
  String get logsService => isEn ? 'Service log' : 'Лог службы';
  String get logsErrors => isEn ? 'Errors' : 'Ошибки';
  String get copyLogs => isEn ? 'Copy logs' : 'Копировать логи';
  String get logsCopied => isEn ? 'Logs copied' : 'Логи скопированы';
  String get clearLogs => isEn ? 'Clear' : 'Очистить';
  String get logsEmpty => isEn ? 'Event log is empty' : 'Журнал событий пуст';
}
