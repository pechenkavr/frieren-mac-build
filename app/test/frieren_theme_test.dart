import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frieren_vpn/app/l10n/app_strings.dart';
import 'package:frieren_vpn/app/providers.dart';
import 'package:frieren_vpn/app/theme/frieren_theme.dart';
import 'package:frieren_vpn/app/widgets/cosmic_backdrop.dart';
import 'package:frieren_vpn/app/widgets/country_flag.dart';
import 'package:frieren_vpn/app/widgets/motion_primitives.dart';
import 'package:frieren_vpn/app/widgets/process_banner.dart';
import 'package:frieren_vpn/core_bridge/dto/models.dart';
import 'package:frieren_vpn/core_bridge/stub_backend.dart';
import 'package:frieren_vpn/features/diagnostics/diagnostics_screen.dart';
import 'package:frieren_vpn/features/about/about_screen.dart';
import 'package:frieren_vpn/features/about/app_update_service.dart';
import 'package:frieren_vpn/features/home/widgets/frieren_mascot_card.dart';
import 'package:frieren_vpn/features/promo/promo_service.dart';
import 'package:frieren_vpn/features/settings/settings_screen.dart';
import 'package:frieren_vpn/main.dart';

class _FakeSettingsNotifier extends SettingsNotifier {
  _FakeSettingsNotifier(super.ref, AppSettingsModel initial) {
    state = AsyncValue.data(initial);
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> update(Map<String, Object?> patch) async {
    final cur = state.value!;
    state = AsyncValue.data(AppSettingsModel(
      activeSubscriptionId: cur.activeSubscriptionId,
      activeNodeId: cur.activeNodeId,
      tunnelMode: (patch['tunnel_mode'] as String?) ?? cur.tunnelMode,
      perAppMode: (patch['per_app_mode'] as String?) ?? cur.perAppMode,
      pingType: (patch['ping_type'] as String?) ?? cur.pingType,
      pingDisplay: (patch['ping_display'] as String?) ?? cur.pingDisplay,
      pingTestUrl: cur.pingTestUrl,
      pingOnLaunch: patch['ping_on_launch'] != null
          ? patch['ping_on_launch'] == 1
          : cur.pingOnLaunch,
      autoSelectFastest: cur.autoSelectFastest,
      fragmentEnabled: patch['fragment_enabled'] != null
          ? patch['fragment_enabled'] == 1
          : cur.fragmentEnabled,
      fragmentPackets: (patch['fragment_packets'] as String?) ?? cur.fragmentPackets,
      fragmentLength: (patch['fragment_length'] as String?) ?? cur.fragmentLength,
      fragmentInterval: (patch['fragment_interval'] as String?) ?? cur.fragmentInterval,
      muxEnabled: patch['mux_enabled'] != null
          ? patch['mux_enabled'] == 1
          : cur.muxEnabled,
      muxConcurrency: cur.muxConcurrency,
      fakeDnsEnabled: patch['fake_dns_enabled'] != null
          ? patch['fake_dns_enabled'] == 1
          : cur.fakeDnsEnabled,
      sniffingEnabled: patch['sniffing_enabled'] != null
          ? patch['sniffing_enabled'] == 1
          : cur.sniffingEnabled,
      allowInsecure: patch['allow_insecure'] != null
          ? patch['allow_insecure'] == 1
          : cur.allowInsecure,
      ipv6Mode: (patch['ipv6_mode'] as String?) ?? cur.ipv6Mode,
      socksPort: (patch['socks_port'] as int?) ?? cur.socksPort,
      httpPort: (patch['http_port'] as int?) ?? cur.httpPort,
      lanSharing: patch['lan_sharing'] != null
          ? patch['lan_sharing'] == 1
          : cur.lanSharing,
      autoConnectOnBoot: cur.autoConnectOnBoot,
      sendHwidDefault: patch['send_hwid_default'] != null
          ? patch['send_hwid_default'] == 1
          : cur.sendHwidDefault,
      interceptHappLinks: patch['intercept_happ_links'] != null
          ? patch['intercept_happ_links'] == 1
          : cur.interceptHappLinks,
      hwid: cur.hwid,
      themeMode: (patch['theme_mode'] as String?) ?? cur.themeMode,
      locale: (patch['locale'] as String?) ?? cur.locale,
    ));
  }
}

void main() {
  test('Dark OLED Frieren theme exposes custom monochrome tokens', () {
    final dark = FrierenTheme.dark();

    expect(dark.brightness, Brightness.dark);
    expect(dark.scaffoldBackgroundColor, const Color(0xFF000000));
    expect(dark.extension<FrierenThemeTokens>(), isNotNull);
  });

  test('AppStrings switches cleanly between ru and en', () {
    const ru = AppStrings('ru');
    const en = AppStrings('en');
    expect(ru.navSettings, 'Настройки');
    expect(en.navSettings, 'Settings');
    expect(en.routingWarningTitle, 'Advanced Users Only');
  });

  testWidgets('FrierenMascotHero renders state captions in Dark OLED theme',
      (tester) async {
    await tester.pumpWidget(
      FrierenLocaleScope(
        lang: 'ru',
        child: MaterialApp(
          theme: FrierenTheme.dark(),
          darkTheme: FrierenTheme.dark(),
          themeMode: ThemeMode.dark,
          home: const Scaffold(
            body: FrierenMascotHero(
              state: VpnConnectionState.error,
              hasNodes: true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Попалась в мимика! Проверьте логи'), findsOneWidget);
  });

  testWidgets('SettingsScreen switches language to English without errors',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(StubVpnBackend()),
          settingsProvider.overrideWith(
            (ref) => _FakeSettingsNotifier(ref, const AppSettingsModel(hwid: 'test-hwid')),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final s = ref.watch(settingsProvider).value!;
            return FrierenLocaleScope(
              lang: s.locale,
              child: MaterialApp(
                theme: FrierenTheme.dark(),
                home: const Scaffold(body: SettingsScreen()),
              ),
            );
          },
        ),
      ),
    );

    expect(find.text('Настройки интерфейса'), findsOneWidget);
    await tester.tap(find.text('Русский'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();

    expect(find.text('Interface Settings'), findsOneWidget);
  });

  testWidgets('TopProcessBanner shows running process until completion',
      (tester) async {
    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: FrierenTheme.dark(),
          home: Scaffold(
            body: Stack(
              children: [
                Consumer(
                  builder: (_, ref, __) {
                    capturedRef = ref;
                    return const SizedBox.expand();
                  },
                ),
                const TopProcessBanner(),
              ],
            ),
          ),
        ),
      ),
    );

    capturedRef.read(processBannerProvider.notifier).start('Подключаюсь к США #1...');
    await tester.pump();
    expect(find.text('Подключаюсь к США #1...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    capturedRef.read(processBannerProvider.notifier).update(
          'Скачиваю geosite.dat...',
          progress: 0.45,
          detail: '45% • 6.0 / 13.3 MB',
        );
    await tester.pump();
    expect(find.text('Скачиваю geosite.dat...'), findsOneWidget);
    expect(find.text('45% • 6.0 / 13.3 MB'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    capturedRef.read(processBannerProvider.notifier).complete('Подключено: США #1');
    await tester.pump();
    expect(find.text('Подключено: США #1'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline_rounded), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('NoSubscriptionPromoCard renders support bot and placeholder website',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: FrierenLocaleScope(
          lang: 'ru',
          child: MaterialApp(
            theme: FrierenTheme.dark(),
            home: const Scaffold(body: NoSubscriptionPromoCard()),
          ),
        ),
      ),
    );

    expect(
      find.text('Нет активной подписки?\nМожете оформить её у нас!'),
      findsOneWidget,
    );
    expect(find.text('@FrierenVPN_bot'), findsOneWidget);
    expect(find.text('Сайт'), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        child: FrierenLocaleScope(
          lang: 'ru',
          child: MaterialApp(
            theme: FrierenTheme.dark(),
            home: const Scaffold(body: NoSubscriptionPromoCard(compact: true)),
          ),
        ),
      ),
    );
    expect(find.text('Нет активной подписки?'), findsOneWidget);
    expect(find.text('Оформить'), findsOneWidget);
  });

  testWidgets('CountryFlagIcon draws vector flags without 2-letter text fallback for known countries',
      (tester) async {
    expect(formatServerDisplayName('🇺🇸 USA #1'), 'USA #1');
    expect(formatServerDisplayName('🇫🇮'), '🇫🇮');

    await tester.pumpWidget(
      MaterialApp(
        theme: FrierenTheme.dark(),
        home: const Scaffold(
          body: Row(
            children: [
              CountryFlagIcon(countryCode: 'US'),
              CountryFlagIcon(countryCode: 'BG'),
              CountryFlagIcon(countryCode: 'FI'),
              CountryFlagIcon(countryCode: 'NL'),
              CountryFlagIcon(countryCode: null),
            ],
          ),
        ),
      ),
    );

    expect(find.text('US'), findsNothing);
    expect(find.text('BG'), findsNothing);
    expect(find.text('FI'), findsNothing);
    expect(find.text('NL'), findsNothing);
    expect(find.byType(CustomPaint), findsAtLeastNWidgets(4));
    expect(find.byIcon(Icons.public_rounded), findsOneWidget);
  });

  testWidgets('ManaShieldReactor transitions cleanly through disconnected/connecting/connected',
      (tester) async {
    Widget buildReactor(VpnConnectionState state) {
      return MaterialApp(
        theme: FrierenTheme.dark(),
        home: Scaffold(
          body: Center(
            child: ManaShieldReactor(
              state: state,
              onPressed: () {},
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildReactor(VpnConnectionState.disconnected));
    expect(find.byIcon(Icons.power_settings_new_rounded), findsOneWidget);

    await tester.pumpWidget(buildReactor(VpnConnectionState.connecting));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pumpWidget(buildReactor(VpnConnectionState.connected));
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byIcon(Icons.shield_rounded), findsOneWidget);
  });

  testWidgets('DiagnosticsScreen switches between Stats and Logs via MotionSegmentedBar',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(StubVpnBackend()),
        ],
        child: FrierenLocaleScope(
          lang: 'ru',
          child: MaterialApp(
            theme: FrierenTheme.dark(),
            home: const Scaffold(body: DiagnosticsScreen()),
          ),
        ),
      ),
    );

    expect(find.text('Статистика'), findsOneWidget);
    expect(find.text('Логи'), findsOneWidget);
    expect(find.text('Время подключения'), findsOneWidget);

    await tester.tap(find.text('Логи'));
    await tester.pumpAndSettle();
    expect(find.text('Журнал событий пуст'), findsOneWidget);
  });

  testWidgets('CosmicManaStage and CosmicTrafficWave render and advance frames cleanly',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: FrierenTheme.dark(),
        home: const Scaffold(
          body: CosmicManaStage(
            state: VpnConnectionState.connected,
            throughputBps: 1024 * 512,
            child: CosmicTrafficWave(
              rxBps: 1024 * 512,
              txBps: 1024 * 64,
              rxColor: Color(0xFF22F0B0),
              txColor: Color(0xFF809BFF),
            ),
          ),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CosmicManaStage), findsOneWidget);
    expect(find.byType(CosmicTrafficWave), findsOneWidget);
  });

  testWidgets('SolairScrubberDock, LiveRoutePipeline and RadialTelemetryRing render and animate',
      (tester) async {
    int selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: FrierenTheme.dark(),
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Column(
              children: const [
                RadialTelemetryRing(
                  progress: 0.78,
                  centerValue: '78%',
                  label: 'PROXY',
                  color: Color(0xFF22F0B0),
                ),
                LiveRoutePipeline(
                  state: VpnConnectionState.connected,
                  serverLabel: 'USA #1',
                  modeLabel: 'TUN',
                ),
              ],
            ),
            bottomNavigationBar: SolairScrubberDock(
              items: const [
                (Icons.shield_outlined, Icons.shield_rounded, 'Главная'),
                (Icons.dns_outlined, Icons.dns_rounded, 'Подписки'),
              ],
              selectedIndex: selected,
              onSelect: (i) => setState(() => selected = i),
            ),
          ),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('78%'), findsOneWidget);
    expect(find.text('USA #1'), findsOneWidget);
    await tester.tap(find.text('Подписки'));
    await tester.pump(const Duration(milliseconds: 260));
    expect(selected, 1);
  });

  testWidgets('LaunchStarburstOverlay fills viewport and IntroWarpStarsPainter paints safely at small sizes',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: FrierenTheme.dark(),
        home: Stack(
          children: const [
            SizedBox(width: 800, height: 600),
            LaunchStarburstOverlay(),
          ],
        ),
      ),
    );
    await tester.pump();
    final overlaySize = tester.getSize(find.byType(LaunchStarburstOverlay));
    expect(overlaySize.width, 800);
    expect(overlaySize.height, 600);

    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('FrierenVPN App'), findsOneWidget);

    for (int i = 0; i < 7; i++) {
      await tester.pump(const Duration(milliseconds: 450));
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: FrierenTheme.dark(),
        home: const Center(
          child: SizedBox(
            width: 232,
            height: 59,
            child: CustomPaint(
              painter: IntroWarpStarsPainter(
                progress: 0.42,
                starColor: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('AboutScreen displays Happ-style metadata rows and checks updates',
      (tester) async {
    expect(AppUpdateController.isVersionNewer('1.2.0', '1.0.0'), isTrue);
    expect(AppUpdateController.isVersionNewer('1.0.0', '1.0.0'), isFalse);
    expect(AppUpdateController.isVersionNewer('0.9.5', '1.0.0'), isFalse);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(StubVpnBackend()),
          appUpdateProvider.overrideWith(
            (ref) => AppUpdateController(seedMirrors: const []),
          ),
          settingsProvider.overrideWith(
            (ref) => _FakeSettingsNotifier(
              ref,
              const AppSettingsModel(hwid: 'frieren-hwid-test-01'),
            ),
          ),
        ],
        child: FrierenLocaleScope(
          lang: 'ru',
          child: MaterialApp(
            theme: FrierenTheme.dark(),
            home: const AboutScreen(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('О программе'), findsOneWidget);
    expect(find.text(FrierenAppMeta.appVersionDisplay), findsOneWidget);
    expect(find.text('frieren-hwid-test-01'), findsOneWidget);
    expect(find.text('https://download.frieren.lol'), findsOneWidget);
    expect(find.text('https://site.frieren.lol'), findsOneWidget);
    expect(find.text('Third-Party Licenses'), findsOneWidget);
    expect(find.text('Показать'), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('У вас установлена последняя версия'), findsOneWidget);
    await tester.tap(find.text('Проверить обновления'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Проверка обновлений...'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('У вас установлена последняя версия'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('AppUpdateController checks mirrors and parses Linux & macOS releases',
      () async {
    const fakeManifest = '''
{
  "schema": 1,
  "latest": {
    "windows": "1.2.0",
    "android": "1.2.0",
    "linux": "1.2.0",
    "macos": "1.2.0"
  },
  "releases": [
    {
      "version": "1.2.0",
      "build": 12,
      "released_at": "2026-12-05T20:00:00Z",
      "critical": false,
      "changelog": { "ru": "Новые сборки Linux/macOS", "en": "Linux & macOS support" },
      "artifacts": {
        "windows_installer": { "path": "files/windows/1.2.0/FrierenVPN-App-Setup-1.2.0-x64.exe", "sha256": "aaa" },
        "android_apk": { "path": "files/android/1.2.0/FrierenVPN-App-1.2.0.apk", "sha256": "bbb" },
        "linux_tarball": { "path": "files/linux/1.2.0/FrierenVPN-App-1.2.0-amd64.deb", "sha256": "ccc" },
        "macos_dmg": { "path": "files/macos/1.2.0/FrierenVPN-App-1.2.0.dmg", "sha256": "ddd" }
      }
    }
  ]
}
''';
    const fakeMirrors = '''
{
  "mirrors": [
    { "url": "https://updates.frieren.lol", "priority": 1, "weight": 100 },
    { "url": "https://m2.example.org", "priority": 2, "weight": 50 }
  ]
}
''';
    final mockClient = MockClient((req) async {
      const jsonHeaders = {'content-type': 'application/json; charset=utf-8'};
      if (req.url.path.endsWith('/versions.json')) {
        return http.Response(fakeManifest, 200, headers: jsonHeaders);
      }
      if (req.url.path.endsWith('/mirrors.json')) {
        return http.Response(fakeMirrors, 200, headers: jsonHeaders);
      }
      return http.Response('not found', 404);
    });

    final ctrl = AppUpdateController(
      httpClient: mockClient,
      seedMirrors: const ['https://updates.frieren.lol'],
    );
    await ctrl.checkForUpdates(platformOverride: 'linux');
    expect(ctrl.state.status, AppUpdateStatus.available);
    expect(ctrl.state.latestRelease?.version, '1.2.0');
    expect(
      ctrl.state.latestRelease?.downloadPath,
      'files/linux/1.2.0/FrierenVPN-App-1.2.0-amd64.deb',
    );
    expect(ctrl.state.mirrors.length, 2);

    await ctrl.checkForUpdates(platformOverride: 'macos');
    expect(
      ctrl.state.latestRelease?.downloadPath,
      'files/macos/1.2.0/FrierenVPN-App-1.2.0.dmg',
    );

    expect(AppUpdateController.isVersionNewer('1.0.0', '1.0.0-beta'), isTrue);
    expect(AppUpdateController.isVersionNewer('1.0.0-beta', '1.0.0-beta'), isFalse);
  });
}
