import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'app/l10n/app_strings.dart';
import 'app/providers.dart';
import 'app/theme/frieren_theme.dart';
import 'app/widgets/process_banner.dart';
import 'core_bridge/dto/models.dart';
import 'features/diagnostics/logs_screen.dart';
import 'features/diagnostics/stats_screen.dart';
import 'features/home/home_screen.dart';
import 'features/routing/routing_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/subscriptions/subscriptions_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(1020, 680),
      minimumSize: Size(440, 600),
      center: true,
      title: 'FrierenVPN',
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  runApp(const ProviderScope(child: FrierenVpnApp()));
}

class FrierenVpnApp extends ConsumerStatefulWidget {
  const FrierenVpnApp({super.key});

  @override
  ConsumerState<FrierenVpnApp> createState() => _FrierenVpnAppState();
}

class _FrierenVpnAppState extends ConsumerState<FrierenVpnApp>
    with TrayListener, WindowListener {
  final _scaffoldKey = GlobalKey<ScaffoldMessengerState>();
  final List<ProviderSubscription<dynamic>> _traySubs = [];
  StreamSubscription<Uri>? _linkSub;
  String _lastTraySig = '';

  @override
  void initState() {
    super.initState();
    _bootstrap();
    if (Platform.isWindows) {
      _traySubs.addAll([
        ref.listenManual(vpnStatusProvider, (_, __) => unawaited(_rebuildTrayMenu())),
        ref.listenManual(
            subscriptionsProvider, (_, __) => unawaited(_rebuildTrayMenu())),
        ref.listenManual(allNodesProvider, (_, __) => unawaited(_rebuildTrayMenu())),
        ref.listenManual(settingsProvider, (_, __) => unawaited(_rebuildTrayMenu())),
      ]);
    }
  }

  Future<void> _bootstrap() async {
    try {
      await ref.read(backendProvider).init();
      if (Platform.isWindows) {
        final conflict = await ref.read(backendProvider).detectConflicts();
        if (conflict.hasConflict) {
          ref.read(processBannerProvider.notifier).fail(
                'Обнаружен сторонний VPN (${conflict.summary})',
                autoHide: const Duration(seconds: 6),
              );
        }
      }
    } catch (e) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(processBannerProvider.notifier).fail(
              e.toString().replaceFirst('Exception: ', ''),
            );
      });
    }

    if (Platform.isWindows) {
      trayManager.addListener(this);
      windowManager.addListener(this);
      await windowManager.setPreventClose(true);
      await _setupTray();
    }

    _listenDeepLinks();
    unawaited(ref.read(vpnControllerProvider).runStartupAutomation());
  }

  Future<void> _setupTray() async {
    try {
      await trayManager.setIcon('assets/icons/app_icon.ico');
      await trayManager.setToolTip('FrierenVPN');
      await _rebuildTrayMenu();
    } catch (_) {}
  }

  Future<void> _rebuildTrayMenu({
    VpnStatusDto? status,
    List<SubscriptionModel>? subs,
    List<ServerNodeModel>? nodes,
    int? activeNodeId,
  }) async {
    if (!Platform.isWindows) return;
    final st = status ??
        ref.read(vpnStatusProvider).valueOrNull ??
        const VpnStatusDto(state: VpnConnectionState.disconnected);
    final subList = subs ?? ref.read(subscriptionsProvider).valueOrNull ?? [];
    final nodeList = nodes ?? ref.read(allNodesProvider).valueOrNull ?? [];
    final curNodeId =
        activeNodeId ?? ref.read(settingsProvider).valueOrNull?.activeNodeId;

    final sig =
        '${st.state.name}|$curNodeId|${subList.map((s) => "${s.id}:${s.title}").join(",")}|${nodeList.map((n) => "${n.id}:${n.name}:${n.lastPingMs}").join(",")}';
    if (sig == _lastTraySig) return;
    _lastTraySig = sig;

    final activeNode = nodeList.where((n) => n.id == curNodeId).firstOrNull;
    final isConnected = st.state == VpnConnectionState.connected;
    final isConnecting = st.state == VpnConnectionState.connecting;

    MenuItem buildNodeItem(ServerNodeModel n) {
      final pingStr = (n.lastPingMs ?? -1) > 0 ? ' (${n.lastPingMs} ms)' : '';
      return MenuItem.checkbox(
        key: 'node:${n.id}',
        label: '${n.name}$pingStr',
        checked: n.id == curNodeId,
      );
    }

    final serverMenuItems = <MenuItem>[
      MenuItem(key: 'fastest', label: '⚡ Выбрать быстрейший'),
      MenuItem.separator(),
    ];

    if (subList.length <= 1) {
      for (final n in nodeList) {
        serverMenuItems.add(buildNodeItem(n));
      }
    } else {
      for (final sub in subList) {
        final subNodes =
            nodeList.where((n) => n.subscriptionId == sub.id).toList();
        if (subNodes.isEmpty) continue;
        serverMenuItems.add(
          MenuItem.submenu(
            key: 'sub:${sub.id}',
            label: sub.title,
            submenu: Menu(items: [
              for (final n in subNodes) buildNodeItem(n),
            ]),
          ),
        );
      }
    }

    final statusLabel = isConnected
        ? '● Подключено: ${activeNode?.name ?? "VPN"}'
        : isConnecting
            ? '◌ Подключение...'
            : '○ Отключено${activeNode != null ? " • ${activeNode.name}" : ""}';

    try {
      await trayManager.setToolTip(
        isConnected && activeNode != null
            ? 'FrierenVPN — ${activeNode.name}'
            : 'FrierenVPN',
      );
      await trayManager.setContextMenu(Menu(items: [
        MenuItem(key: 'status', label: statusLabel, disabled: true),
        MenuItem(
          key: 'toggle',
          label: (isConnected || isConnecting) ? 'Отключить VPN' : 'Подключить VPN',
          disabled: nodeList.isEmpty && !isConnected && !isConnecting,
        ),
        MenuItem.submenu(
          key: 'servers',
          label: 'Серверы',
          disabled: nodeList.isEmpty,
          submenu: Menu(items: serverMenuItems),
        ),
        MenuItem.separator(),
        MenuItem(key: 'show', label: 'Открыть FrierenVPN'),
        MenuItem(key: 'exit', label: 'Выход'),
      ]));
    } catch (_) {}
  }

  void _listenDeepLinks() {
    final appLinks = AppLinks();
    _linkSub = appLinks.uriLinkStream.listen((uri) async {
      final raw = uri.toString();
      final settings = ref.read(settingsProvider).valueOrNull;
      if (raw.toLowerCase().startsWith('happ://') &&
          settings?.interceptHappLinks == false) {
        return;
      }
      try {
        await ref.read(vpnControllerProvider).importRawInput(raw);
      } catch (_) {}
    });
  }

  @override
  void onTrayIconMouseDown() {
    windowManager.show();
    windowManager.focus();
  }

  @override
  void onTrayIconRightMouseDown() async {
    await _rebuildTrayMenu();
    await trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    final key = menuItem.key ?? '';
    if (key == 'show') {
      await windowManager.show();
      await windowManager.focus();
      return;
    }
    if (key == 'toggle') {
      try {
        await ref.read(vpnControllerProvider).toggleConnection();
      } catch (_) {}
      return;
    }
    if (key == 'fastest') {
      try {
        final best = await ref.read(vpnControllerProvider).pickFastestNode();
        if (best != null) {
          await ref.read(vpnControllerProvider).connectSelected(nodeId: best.id);
        }
      } catch (_) {}
      return;
    }
    if (key.startsWith('node:')) {
      final id = int.tryParse(key.substring(5));
      if (id != null) {
        try {
          await ref.read(vpnControllerProvider).connectSelected(nodeId: id);
        } catch (_) {}
      }
      return;
    }
    if (key == 'exit') {
      await ref.read(backendProvider).dispose();
      await windowManager.setPreventClose(false);
      await windowManager.close();
    }
  }

  @override
  void onWindowClose() async {
    if (Platform.isWindows) {
      await windowManager.hide();
    }
  }

  @override
  void dispose() {
    for (final sub in _traySubs) {
      sub.close();
    }
    _traySubs.clear();
    _linkSub?.cancel();
    if (Platform.isWindows) {
      trayManager.removeListener(this);
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeAndLocale = ref.watch(
      settingsProvider.select((s) {
        final v = s.valueOrNull;
        return (v?.themeMode ?? 'system', v?.locale == 'en' ? 'en' : 'ru');
      }),
    );

    final modeStr = themeAndLocale.$1;
    final localeStr = themeAndLocale.$2;
    final themeMode = modeStr == 'light'
        ? ThemeMode.light
        : modeStr == 'dark'
            ? ThemeMode.dark
            : ThemeMode.system;

    return FrierenLocaleScope(
      lang: localeStr,
      child: MaterialApp(
        title: 'FrierenVPN',
        navigatorKey: appNavigatorKey,
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: _scaffoldKey,
        locale: Locale(localeStr),
        theme: FrierenTheme.light(),
        darkTheme: FrierenTheme.dark(),
        themeMode: themeMode,
        themeAnimationDuration: Duration.zero,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('ru'), Locale('en')],
        home: const _MainShell(),
      ),
    );
  }
}

class _MainShell extends ConsumerStatefulWidget {
  const _MainShell();

  @override
  ConsumerState<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<_MainShell>
    with WidgetsBindingObserver {
  int _index = 0;
  int _routingInitialTab = 0;
  bool _inBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bg = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (bg != _inBackground && mounted) {
      setState(() => _inBackground = bg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 780;
    final status = ref.watch(vpnStatusProvider).valueOrNull ??
        const VpnStatusDto(state: VpnConnectionState.disconnected);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final s = AppStrings.of(context);

    final pages = [
      HomeScreen(
        onOpenSubscriptions: () => setState(() => _index = 1),
        onOpenRouting: () => setState(() {
          _routingInitialTab = 0;
          _index = 2;
        }),
      ),
      SubscriptionsScreen(
        onNodeSelected: () => setState(() => _index = 0),
      ),
      RoutingScreen(initialTab: _routingInitialTab),
      SettingsScreen(
        onOpenRouting: () => setState(() {
          _routingInitialTab = 0;
          _index = 2;
        }),
        onOpenPerApp: () => setState(() {
          _routingInitialTab = 1;
          _index = 2;
        }),
        onOpenLogs: () => setState(() => _index = 5),
      ),
      const StatsScreen(),
      const LogsScreen(),
    ];

    final titles = [
      'FrierenVPN',
      s.titleSubs,
      s.titleRouting,
      s.titleSettings,
      s.titleStats,
      s.titleLogs,
    ];

    final stackChildren = [
      for (int i = 0; i < pages.length; i++)
        TickerMode(
          enabled: !_inBackground && _index == i,
          child: RepaintBoundary(child: pages[i]),
        ),
    ];

    final appBar = AppBar(
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(height: 1, color: tokens.cardBorder),
      ),
      title: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset(
              'assets/icons/app_icon.jpg',
              width: 28,
              height: 28,
              cacheWidth: 64,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 10),
          Text(titles[_index]),
        ],
      ),
      actions: [
        if (!isWide)
          IconButton(
            tooltip: s.navStats,
            icon: Icon(
              Icons.bar_chart_rounded,
              color: _index == 4 ? tokens.manaViolet : null,
            ),
            onPressed: () => setState(() => _index = 4),
          ),
        IconButton(
          tooltip: isDark
              ? (s.isEn ? 'Light theme' : 'Светлая тема')
              : (s.isEn ? 'Dark theme' : 'Тёмная тема'),
          icon: Icon(isDark ? Icons.wb_sunny_outlined : Icons.nights_stay_outlined),
          onPressed: () {
            final next = isDark ? 'light' : 'dark';
            ref.read(settingsProvider.notifier).update({'theme_mode': next});
          },
        ),
        Padding(
          padding: const EdgeInsets.only(right: 14, left: 4),
          child: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: status.state == VpnConnectionState.connected
                  ? tokens.shieldTeal
                  : status.state == VpnConnectionState.error
                      ? tokens.mimicCrimson
                      : tokens.mutedText.withValues(alpha: 0.4),
            ),
          ),
        ),
      ],
    );

    final Widget shell = isWide
        ? Scaffold(
            appBar: appBar,
            body: Row(
              children: [
                NavigationRail(
                  minWidth: 88,
                  selectedIndex: _index,
                  onDestinationSelected: (i) => setState(() => _index = i),
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    NavigationRailDestination(
                      icon: const Icon(Icons.shield_outlined),
                      selectedIcon: const Icon(Icons.shield_rounded),
                      label: Text(s.navHome),
                    ),
                    NavigationRailDestination(
                      icon: const Icon(Icons.dns_outlined),
                      selectedIcon: const Icon(Icons.dns_rounded),
                      label: Text(s.navSubs),
                    ),
                    NavigationRailDestination(
                      icon: const Icon(Icons.alt_route_rounded),
                      label: Text(s.navRouting),
                    ),
                    NavigationRailDestination(
                      icon: const Icon(Icons.tune_rounded),
                      label: Text(s.navSettings),
                    ),
                    NavigationRailDestination(
                      icon: const Icon(Icons.bar_chart_rounded),
                      label: Text(s.navStats),
                    ),
                    NavigationRailDestination(
                      icon: const Icon(Icons.terminal_rounded),
                      label: Text(s.navLogs),
                    ),
                  ],
                ),
                VerticalDivider(width: 1, color: tokens.cardBorder),
                Expanded(child: IndexedStack(index: _index, children: stackChildren)),
              ],
            ),
          )
        : Scaffold(
            appBar: appBar,
            body: IndexedStack(index: _index, children: stackChildren),
            bottomNavigationBar: NavigationBar(
              selectedIndex: _index == 5 ? 4 : (_index == 4 ? 0 : _index),
              onDestinationSelected: (i) => setState(() => _index = (i == 4 ? 5 : i)),
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.shield_outlined),
                  selectedIcon: const Icon(Icons.shield_rounded),
                  label: s.navHome,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.dns_outlined),
                  selectedIcon: const Icon(Icons.dns_rounded),
                  label: s.navSubs,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.alt_route_rounded),
                  label: s.navRouting,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.tune_rounded),
                  label: s.navSettings,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.terminal_rounded),
                  label: s.navLogs,
                ),
              ],
            ),
          );

    return Stack(
      children: [
        shell,
        const TopProcessBanner(),
      ],
    );
  }
}
