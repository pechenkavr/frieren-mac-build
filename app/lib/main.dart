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
import 'app/theme/frieren_motion.dart';
import 'app/theme/frieren_theme.dart';
import 'app/widgets/cosmic_backdrop.dart';
import 'app/widgets/motion_primitives.dart';
import 'app/widgets/process_banner.dart';
import 'core_bridge/dto/models.dart';
import 'features/about/about_screen.dart';
import 'features/about/app_update_service.dart';
import 'features/diagnostics/diagnostics_screen.dart';
import 'features/home/home_screen.dart';
import 'features/routing/routing_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/subscriptions/subscriptions_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(1160, 760),
      minimumSize: Size(440, 620),
      center: true,
      title: 'FrierenVPN App',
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

  static bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    _bootstrap();
    if (_isDesktop) {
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

    if (_isDesktop) {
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
      await trayManager.setIcon(
        Platform.isWindows
            ? 'assets/icons/app_icon.ico'
            : 'assets/icons/app_icon.jpg',
      );
      await trayManager.setToolTip('FrierenVPN App');
      await _rebuildTrayMenu();
    } catch (_) {}
  }

  Future<void> _rebuildTrayMenu({
    VpnStatusDto? status,
    List<SubscriptionModel>? subs,
    List<ServerNodeModel>? nodes,
    int? activeNodeId,
  }) async {
    if (!_isDesktop) return;
    final st = status ??
        ref.read(vpnStatusProvider).valueOrNull ??
        const VpnStatusDto(state: VpnConnectionState.disconnected);
    final subList = subs ?? ref.read(subscriptionsProvider).valueOrNull ?? [];
    final nodeList = nodes ?? ref.read(allNodesProvider).valueOrNull ?? [];
    final settings = ref.read(settingsProvider).valueOrNull;
    final resolvedActive = resolveActiveNode(
      nodes: nodeList,
      status: st,
      settings: settings,
    );
    final curNodeId = activeNodeId ?? resolvedActive?.id ?? settings?.activeNodeId;

    final sig =
        '${st.state.name}|$curNodeId|${subList.map((s) => "${s.id}:${s.title}").join(",")}|${nodeList.map((n) => "${n.id}:${n.name}:${n.lastPingMs}").join(",")}';
    if (sig == _lastTraySig) return;
    _lastTraySig = sig;

    final activeNode =
        nodeList.where((n) => n.id == curNodeId).firstOrNull ?? resolvedActive;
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
            ? 'FrierenVPN App — ${activeNode.name}'
            : 'FrierenVPN App',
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
        MenuItem(key: 'show', label: 'Открыть FrierenVPN App'),
        MenuItem(key: 'exit', label: 'Выход'),
      ]));
    } catch (e) {
      debugPrint('trayManager update error: $e');
    }
  }

  void _listenDeepLinks() {
    final appLinks = AppLinks();
    Future<void> handleUri(Uri uri) async {
      final raw = uri.toString();
      var settings = ref.read(settingsProvider).valueOrNull;
      if (settings == null) {
        try {
          settings = await ref.read(databaseProvider).getSettings();
        } catch (_) {}
      }
      if (raw.toLowerCase().startsWith('happ://') &&
          settings?.interceptHappLinks == false) {
        return;
      }
      try {
        await ref.read(vpnControllerProvider).importRawInput(raw);
      } catch (_) {}
    }

    unawaited(
      appLinks.getInitialLink().then((uri) {
        if (uri != null) return handleUri(uri);
      }).catchError((_) {}),
    );
    _linkSub = appLinks.uriLinkStream.listen((uri) {
      unawaited(handleUri(uri));
    });
  }

  @override
  void onTrayIconMouseDown() {
    windowManager.show();
    windowManager.focus();
  }

  @override
  void onTrayIconRightMouseDown() async {
    try {
      if (_lastTraySig.isEmpty) {
        await _rebuildTrayMenu();
      }
      await trayManager.popUpContextMenu(bringAppToFront: true);
    } catch (e) {
      debugPrint('trayManager popUpContextMenu error: $e');
    }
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
        // pickFastestNode already connects to the fastest server
        await ref.read(vpnControllerProvider).pickFastestNode();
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
      try {
        await ref
            .read(backendProvider)
            .dispose()
            .timeout(const Duration(seconds: 5), onTimeout: () {});
      } catch (_) {}
      try {
        await windowManager.setPreventClose(false);
        await windowManager.destroy();
      } catch (_) {}
      exit(0);
    }
  }

  @override
  void onWindowClose() async {
    if (_isDesktop) {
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
    if (_isDesktop) {
      trayManager.removeListener(this);
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final localeStr = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.locale == 'en' ? 'en' : 'ru'),
    );

    return FrierenLocaleScope(
      lang: localeStr,
      child: MaterialApp(
        title: 'FrierenVPN App',
        navigatorKey: appNavigatorKey,
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: _scaffoldKey,
        locale: Locale(localeStr),
        theme: FrierenTheme.dark(),
        darkTheme: FrierenTheme.dark(),
        themeMode: ThemeMode.dark,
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
  final Set<int> _visitedTabs = {0};
  int _routingInitialTab = 0;
  int _diagInitialTab = 0;
  bool _inBackground = false;

  void _selectTab(int i) {
    setState(() {
      _index = i;
      _visitedTabs.add(i);
    });
  }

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
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(settingsProvider.notifier).load());
      unawaited(ref.read(vpnControllerProvider).syncStatusFromBackend());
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
    final hasUpdate = ref.watch(appUpdateProvider.select((u) => u.hasUpdate));

    final pages = [
      HomeScreen(
        onOpenSubscriptions: () => _selectTab(1),
        onOpenRouting: () {
          _routingInitialTab = 0;
          _selectTab(2);
        },
      ),
      SubscriptionsScreen(
        onNodeSelected: () => _selectTab(0),
      ),
      RoutingScreen(initialTab: _routingInitialTab),
      DiagnosticsScreen(initialTab: _diagInitialTab),
      SettingsScreen(
        onOpenRouting: () {
          _routingInitialTab = 0;
          _selectTab(2);
        },
        onOpenPerApp: () {
          _routingInitialTab = 1;
          _selectTab(2);
        },
        onOpenLogs: () {
          _diagInitialTab = 1;
          _selectTab(3);
        },
      ),
    ];

    final titles = [
      'FrierenVPN App',
      s.titleSubs,
      s.titleRouting,
      s.titleMonitor,
      s.titleSettings,
    ];

    final stackChildren = [
      for (int i = 0; i < pages.length; i++)
        _visitedTabs.contains(i)
            ? TickerMode(
                enabled: !_inBackground && _index == i,
                child: RepaintBoundary(
                  child: _TabMotionSlot(
                    active: _index == i,
                    child: pages[i],
                  ),
                ),
              )
            : const SizedBox.shrink(),
    ];

    final isConnected = status.state == VpnConnectionState.connected;
    final isConnecting = status.state == VpnConnectionState.connecting ||
        status.state == VpnConnectionState.disconnecting;
    final statusColor = isConnected
        ? tokens.livePulse
        : isConnecting
            ? tokens.staffGold
            : status.state == VpnConnectionState.error
                ? tokens.mimicCrimson
                : tokens.mutedText.withValues(alpha: 0.45);

    final fastDur = FrierenMotion.resolve(context, FrierenMotion.fast);

    final statusPillLabel = isConnected
        ? (s.isEn ? 'SHIELD ON' : 'ЗАЩИТА')
        : isConnecting
            ? (s.isEn ? 'WARP' : 'ПРЫЖОК')
            : status.state == VpnConnectionState.error
                ? (s.isEn ? 'ERROR' : 'СБОЙ')
                : (s.isEn ? 'IDLE' : 'ПОКОЙ');

    final appBar = AppBar(
      backgroundColor: isDark
          ? const Color(0xFF050505).withValues(alpha: 0.82)
          : Colors.white.withValues(alpha: 0.92),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(
          height: 1,
          color: isConnected
              ? tokens.shieldTeal.withValues(alpha: 0.35)
              : tokens.cardBorder,
        ),
      ),
      title: Row(
        children: [
          AnimatedContainer(
            duration: fastDur,
            curve: FrierenMotion.easeOutCrisp,
            padding: const EdgeInsets.all(1.5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isConnected
                    ? tokens.shieldTeal.withValues(alpha: 0.85)
                    : tokens.cardBorder,
              ),
              boxShadow: isConnected
                  ? [
                      BoxShadow(
                        color: tokens.shieldTeal.withValues(alpha: 0.32),
                        blurRadius: 12,
                      ),
                    ]
                  : const [],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/icons/app_icon.jpg',
                width: 28,
                height: 28,
                cacheWidth: 64,
                fit: BoxFit.cover,
              ),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: AnimatedSwitcher(
              duration: FrierenMotion.resolve(
                context,
                const Duration(milliseconds: 320),
              ),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [
                  ...previous,
                  if (current != null) current,
                ],
              ),
              transitionBuilder: (child, anim) {
                final reveal = CurvedAnimation(
                  parent: anim,
                  curve: const Interval(0.45, 1.0, curve: Curves.easeOutCubic),
                );
                return ClipRect(
                  child: FadeTransition(
                    opacity: reveal,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.28),
                        end: Offset.zero,
                      ).animate(reveal),
                      child: child,
                    ),
                  ),
                );
              },
              child: Text(
                titles[_index],
                key: ValueKey('appbar_${_index}_${titles[_index]}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Tooltip(
            message: s.openAboutTooltip,
            child: MotionPressScale(
              pressedScale: 0.92,
              onTap: () => AboutScreen.open(context),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: tokens.subtleSurface,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: hasUpdate
                        ? tokens.staffGold.withValues(alpha: 0.65)
                        : tokens.cardBorder,
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: hasUpdate ? Colors.white : tokens.mutedText,
                    ),
                    if (hasUpdate)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: tokens.staffGold,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        AnimatedContainer(
          duration: fastDur,
          curve: FrierenMotion.easeOutCrisp,
          margin: const EdgeInsets.only(right: 14),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: tokens.subtleSurface,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: isConnected
                  ? Colors.white.withValues(alpha: 0.45)
                  : isConnecting
                      ? tokens.staffGold.withValues(alpha: 0.50)
                      : tokens.cardBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6.5,
                height: 6.5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: statusColor,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                statusPillLabel,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: isConnected
                      ? Colors.white
                      : isConnecting
                          ? tokens.staffGold
                          : tokens.mutedText,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final navItems = [
      (Icons.shield_outlined, Icons.shield_rounded, s.navHome),
      (Icons.dns_outlined, Icons.dns_rounded, s.navSubs),
      (Icons.alt_route_rounded, Icons.alt_route_rounded, s.navRouting),
      (Icons.monitor_heart_outlined, Icons.monitor_heart_rounded, s.navMonitor),
      (Icons.tune_rounded, Icons.tune_rounded, s.navSettings),
    ];

    final Widget shell = isWide
        ? Scaffold(
            backgroundColor: Colors.transparent,
            appBar: appBar,
            body: IndexedStack(index: _index, children: stackChildren),
            bottomNavigationBar: Container(
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF050505).withValues(alpha: 0.94)
                    : Colors.white.withValues(alpha: 0.96),
                border: Border(top: BorderSide(color: tokens.cardBorder)),
              ),
              child: Center(
                heightFactor: 1.0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 660),
                  child: SolairScrubberDock(
                    items: navItems,
                    selectedIndex: _index,
                    accentColor: isConnected ? tokens.shieldTeal : tokens.manaViolet,
                    onSelect: _selectTab,
                  ),
                ),
              ),
            ),
          )
        : Scaffold(
            backgroundColor: Colors.transparent,
            appBar: appBar,
            body: IndexedStack(index: _index, children: stackChildren),
            bottomNavigationBar: SolairScrubberDock(
              items: navItems,
              selectedIndex: _index,
              accentColor: isConnected ? tokens.shieldTeal : tokens.manaViolet,
              onSelect: _selectTab,
            ),
          );

    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Stack(
        children: [
          _CosmicShellBackdrop(child: shell),
          const TopProcessBanner(),
          const LaunchStarburstOverlay(),
        ],
      ),
    );
  }
}

/// Silky pure monochrome Lunar Eclipse launch sequence:
/// 1. Crisp B&W "FrierenVPN" wordmark glides serenely into focus over subtle eclipse rings.
/// 2. Pure monochrome-framed app icon emerges smoothly upward as the wordmark settles below.
/// 3. Seamless fade directly into the live Cosmic workspace.
class LaunchStarburstOverlay extends StatefulWidget {
  const LaunchStarburstOverlay({super.key});

  @override
  State<LaunchStarburstOverlay> createState() => _LaunchStarburstOverlayState();
}

class _LaunchStarburstOverlayState extends State<LaunchStarburstOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  Timer? _startDelayTimer;
  bool _done = false;

  // Monochrome luminance matrix for 100% pure B&W intro presentation.
  static const List<double> _bwMatrix = <double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0,      0,      0,      1, 0,
  ];

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2700),
    )..addStatusListener((st) {
        if (st == AnimationStatus.completed && mounted) {
          setState(() => _done = true);
        }
      });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _startDelayTimer = Timer(const Duration(milliseconds: 90), () {
        if (mounted && !_done) {
          _ctrl.forward(from: 0.0);
        }
      });
    });
  }

  @override
  void dispose() {
    _startDelayTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return const SizedBox.shrink();
    const fg = Colors.white;

    return SizedBox.expand(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _ctrl.stop();
          setState(() => _done = true);
        },
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, iconWidget) {
            final t = _ctrl.value;

            // Phase 1 (0.00..0.48): Calm weightless wordmark glide into dead center
            final glideU = (t / 0.48).clamp(0.0, 1.0);
            final glideEase = Curves.easeInOutCubic.transform(glideU);

            // Phase 2 (0.36..0.76): Smooth vertical emerge of monochrome icon above title
            final iconU = ((t - 0.36) / 0.40).clamp(0.0, 1.0);
            final iconEase = Curves.easeInOutCubic.transform(iconU);

            // Phase 3 (0.76..1.00): Gentle sine dissolve straight into the live app
            final exitU = ((t - 0.76) / 0.24).clamp(0.0, 1.0);
            final exitEase = Curves.easeInOutSine.transform(exitU);

            final overlayOpacity = (1.0 - exitEase).clamp(0.0, 1.0);
            final sceneScale = 1.0 + 0.018 * exitEase;

            final titleScale = 1.24 - 0.24 * glideEase - 0.04 * iconEase;
            final titleY = (14.0 * (1.0 - glideEase)) + (44.0 * iconEase);
            final titleOpacity =
                Curves.easeOutCubic.transform((t / 0.22).clamp(0.0, 1.0));
            final letterSpacing = 4.2 - 5.2 * glideEase;

            final iconOpacity = iconEase;
            final iconY = 8.0 - 52.0 * iconEase;
            final iconScale = 0.88 + 0.12 * iconEase;

            return Opacity(
              opacity: overlayOpacity,
              child: Transform.scale(
                scale: sceneScale,
                child: Container(
                  color: const Color(0xFF000000),
                  child: Stack(
                    fit: StackFit.expand,
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: IntroWarpStarsPainter(
                            progress: t,
                            starColor: fg,
                          ),
                        ),
                      ),
                      if (iconOpacity > 0.01)
                        Center(
                          child: Opacity(
                            opacity: iconOpacity,
                            child: Transform.translate(
                              offset: Offset(0, iconY),
                              child: Transform.scale(
                                scale: iconScale,
                                child: iconWidget,
                              ),
                            ),
                          ),
                        ),
                      Center(
                        child: Opacity(
                          opacity: titleOpacity,
                          child: Transform.translate(
                            offset: Offset(0, titleY),
                            child: Transform.scale(
                              scale: titleScale,
                              child: Text(
                                'FrierenVPN App',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 40,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: letterSpacing,
                                  color: fg,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
          child: Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              color: const Color(0xFF080808),
              borderRadius: BorderRadius.circular(23),
              border: Border.all(
                color: fg.withValues(alpha: 0.72),
                width: 1.2,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: ColorFiltered(
                colorFilter: const ColorFilter.matrix(_bwMatrix),
                child: Image.asset(
                  'assets/icons/app_icon.jpg',
                  width: 76,
                  height: 76,
                  cacheWidth: 160,
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class IntroWarpStarsPainter extends CustomPainter {
  final double progress;
  final Color starColor;

  const IntroWarpStarsPainter({
    required this.progress,
    required this.starColor,
  });

  static final Paint _ringPaint = Paint()..style = PaintingStyle.stroke;
  static final Paint _dotPaint = Paint()..style = PaintingStyle.fill;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final maxR = size.longestSide * 0.55;
    if (maxR <= 2.0) return;

    final center = Offset(size.width / 2, size.height / 2);
    final ease = Curves.easeInOutCubic.transform(progress.clamp(0.0, 1.0));
    final fadeEnv = progress < 0.75
        ? Curves.easeOut.transform((progress / 0.35).clamp(0.0, 1.0))
        : (1.0 - ((progress - 0.75) / 0.25)).clamp(0.0, 1.0);

    // Subtle monochrome eclipse aperture rings
    final outerR = (54.0 + ease * (maxR * 0.55)).clamp(12.0, maxR);
    final innerR = (28.0 + ease * (maxR * 0.30)).clamp(8.0, maxR);
    _ringPaint
      ..strokeWidth = 0.9
      ..color = starColor.withValues(alpha: (0.14 * fadeEnv).clamp(0.0, 0.22));
    canvas.drawCircle(center, outerR, _ringPaint);

    _ringPaint
      ..strokeWidth = 1.2
      ..color = starColor.withValues(alpha: (0.24 * fadeEnv).clamp(0.0, 0.32));
    canvas.drawCircle(center, innerR, _ringPaint);

    // Calm drifting monochrome starlight dust (no harsh speed needles)
    const count = 42;
    for (int i = 0; i < count; i++) {
      final angle = (i / count) * 6.283185 + (i % 5) * 0.17;
      final baseR = 36.0 + (i * 23) % (maxR * 0.85);
      final r = (baseR + ease * (18.0 + (i % 4) * 6.0)).clamp(0.0, maxR);
      final x = center.dx + _cos(angle) * r;
      final y = center.dy + _sin(angle) * r;
      final dotSize = (i % 4 == 0) ? 1.5 : 0.9;
      final alpha = ((0.16 + (i % 5) * 0.08) * fadeEnv).clamp(0.0, 0.55);
      _dotPaint.color = starColor.withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), dotSize, _dotPaint);
    }
  }

  static double _cos(double a) => _trig(a + 1.5707963);
  static double _sin(double a) => _trig(a);
  static double _trig(double x) {
    const pi2 = 6.2831853;
    x %= pi2;
    if (x > 3.1415926) x -= pi2;
    if (x < -3.1415926) x += pi2;
    final x2 = x * x;
    return x * (1.0 - x2 / 6.0 + (x2 * x2) / 120.0);
  }

  @override
  bool shouldRepaint(covariant IntroWarpStarsPainter old) =>
      old.progress != progress;
}

/// Isolates high-frequency traffic stats from rebuilding [IndexedStack] children.
class _CosmicShellBackdrop extends ConsumerWidget {
  final Widget child;
  const _CosmicShellBackdrop({required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(vpnStatusProvider).valueOrNull ??
        const VpnStatusDto(state: VpnConnectionState.disconnected);
    final stats =
        ref.watch(trafficStatsProvider).valueOrNull ?? const TrafficStatsDto();

    return CosmicManaStage(
      state: status.state,
      throughputBps: stats.rxBps + stats.txBps,
      child: child,
    );
  }
}

/// Smooth velvet glide + depth scale transition for IndexedStack tabs.
class _TabMotionSlot extends StatelessWidget {
  final bool active;
  final Widget child;
  const _TabMotionSlot({required this.active, required this.child});

  @override
  Widget build(BuildContext context) {
    final slideDur = FrierenMotion.resolve(context, FrierenMotion.morph);
    final fadeDur = FrierenMotion.resolve(context, FrierenMotion.standard);
    return IgnorePointer(
      ignoring: !active,
      child: AnimatedSlide(
        offset: active ? Offset.zero : const Offset(0, 0.014),
        duration: slideDur,
        curve: FrierenMotion.easeInOutMorph,
        child: AnimatedOpacity(
          opacity: active ? 1.0 : 0.0,
          duration: fadeDur,
          curve: FrierenMotion.easeOutCrisp,
          child: AnimatedScale(
            scale: active ? 1.0 : 0.985,
            duration: slideDur,
            curve: FrierenMotion.easeOutCrisp,
            child: child,
          ),
        ),
      ),
    );
  }
}
