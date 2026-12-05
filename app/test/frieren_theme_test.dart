import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frieren_vpn/app/l10n/app_strings.dart';
import 'package:frieren_vpn/app/providers.dart';
import 'package:frieren_vpn/app/theme/frieren_theme.dart';
import 'package:frieren_vpn/app/widgets/country_flag.dart';
import 'package:frieren_vpn/app/widgets/process_banner.dart';
import 'package:frieren_vpn/core_bridge/dto/models.dart';
import 'package:frieren_vpn/core_bridge/stub_backend.dart';
import 'package:frieren_vpn/features/home/widgets/frieren_mascot_card.dart';
import 'package:frieren_vpn/features/promo/promo_service.dart';
import 'package:frieren_vpn/features/settings/settings_screen.dart';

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
  test('Light and Dark Frieren themes expose custom theme tokens', () {
    final light = FrierenTheme.light();
    final dark = FrierenTheme.dark();

    expect(light.brightness, Brightness.light);
    expect(dark.brightness, Brightness.dark);
    expect(light.extension<FrierenThemeTokens>(), isNotNull);
    expect(dark.extension<FrierenThemeTokens>(), isNotNull);
  });

  test('AppStrings switches cleanly between ru and en', () {
    const ru = AppStrings('ru');
    const en = AppStrings('en');
    expect(ru.navSettings, 'Настройки');
    expect(en.navSettings, 'Settings');
    expect(en.routingWarningTitle, 'Advanced Users Only');
  });

  testWidgets('FrierenMascotHero renders state captions in Light and Dark themes',
      (tester) async {
    await tester.pumpWidget(
      FrierenLocaleScope(
        lang: 'ru',
        child: MaterialApp(
          theme: FrierenTheme.light(),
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
    expect(find.text('Сайт (скоро)'), findsOneWidget);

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
}
