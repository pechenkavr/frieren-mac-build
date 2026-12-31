import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_motion.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/cosmic_backdrop.dart';
import '../../app/widgets/country_flag.dart';
import '../../app/widgets/motion_primitives.dart';
import '../../core_bridge/dto/models.dart';
import '../promo/promo_service.dart';
import '../subscriptions/widgets/subscription_actions_menu.dart';
import 'widgets/frieren_mascot_card.dart';

class HomeScreen extends ConsumerStatefulWidget {
  final VoidCallback onOpenSubscriptions;
  final VoidCallback onOpenRouting;

  const HomeScreen({
    super.key,
    required this.onOpenSubscriptions,
    required this.onOpenRouting,
  });

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _busy = false;
  bool _pinging = false;
  final Set<int> _refreshingSubIds = {};
  final Set<int> _pingingSubIds = {};
  final Set<int> _pingingNodeIds = {};
  final Set<int> _collapsedSubIds = {};
  String _lastTunEngine = 'tun';
  String _search = '';
  Timer? _sessionTimer;
  final ValueNotifier<Duration> _elapsed = ValueNotifier(Duration.zero);
  int? _lastConnectedAt;

  @override
  void dispose() {
    _sessionTimer?.cancel();
    _elapsed.dispose();
    super.dispose();
  }

  void _syncTimer(VpnStatusDto status, bool tickerActive) {
    if (status.state == VpnConnectionState.connected && status.connectedAt != null) {
      _lastConnectedAt = status.connectedAt;
      if (!tickerActive) {
        _sessionTimer?.cancel();
        _sessionTimer = null;
        return;
      }
      if (_sessionTimer == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _updateElapsed();
        });
        _sessionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) _updateElapsed();
        });
      }
    } else {
      _lastConnectedAt = null;
      _sessionTimer?.cancel();
      _sessionTimer = null;
      if (_elapsed.value != Duration.zero) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _elapsed.value = Duration.zero;
        });
      }
    }
  }

  void _updateElapsed() {
    final started = _lastConnectedAt;
    if (started == null) return;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final diff = (nowSec - started).clamp(0, 99999999);
    _elapsed.value = Duration(seconds: diff);
  }

  Future<void> _onToggle() async {
    final ctrl = ref.read(vpnControllerProvider);
    final st = ref.read(vpnStatusProvider).valueOrNull?.state;
    if (_busy) {
      if (ctrl.isConnecting || st == VpnConnectionState.connecting) {
        try {
          await ctrl.disconnect();
        } catch (_) {}
      }
      return;
    }
    setState(() => _busy = true);
    try {
      await ctrl.toggleConnection();
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectAndMaybeSwitch(ServerNodeModel node, bool isConnected) async {
    await ref.read(settingsProvider.notifier).update({
      'active_node_id': node.id,
      'active_subscription_id': node.subscriptionId,
    });
    if (isConnected) {
      if (_busy) return;
      setState(() => _busy = true);
      try {
        await ref.read(vpnControllerProvider).connectSelected(nodeId: node.id);
      } catch (_) {
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _refreshSub(SubscriptionModel sub) async {
    if (sub.url == null || _refreshingSubIds.contains(sub.id)) return;
    setState(() => _refreshingSubIds.add(sub.id));
    try {
      await ref.read(vpnControllerProvider).addOrRefreshSubscription(
            sub.url!,
            existingSubId: sub.id,
            customUserAgent: sub.customUserAgent,
            forceHwid: sub.alwaysHwid,
          );
    } catch (_) {
    } finally {
      if (mounted) setState(() => _refreshingSubIds.remove(sub.id));
    }
  }

  Future<void> _pingSub(SubscriptionModel sub) async {
    if (_pingingSubIds.contains(sub.id)) return;
    setState(() => _pingingSubIds.add(sub.id));
    try {
      await ref.read(vpnControllerProvider).pingSubscription(sub.id);
    } finally {
      if (mounted) setState(() => _pingingSubIds.remove(sub.id));
    }
  }

  Future<void> _pingSingleNode(ServerNodeModel node) async {
    if (_pingingNodeIds.contains(node.id)) return;
    setState(() => _pingingNodeIds.add(node.id));
    try {
      await ref.read(vpnControllerProvider).pingSingleNode(node.id);
    } finally {
      if (mounted) setState(() => _pingingNodeIds.remove(node.id));
    }
  }

  Future<void> _switchTunnelMode(String mode, bool shouldReconnect) async {
    final prevMode = ref.read(settingsProvider).valueOrNull?.tunnelMode ?? 'tun';
    if (mode == prevMode) return;
    if (mode != 'system_proxy' && mounted) {
      setState(() => _lastTunEngine = mode);
    }
    await ref.read(settingsProvider.notifier).update({'tunnel_mode': mode});
    if (shouldReconnect && !_busy) {
      setState(() => _busy = true);
      try {
        await ref.read(vpnControllerProvider).connectSelected();
      } catch (_) {
        // Keep the user informed via banner; do not silently stay stuck on an unusable engine if core errored
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _importFromDialog() async {
    final sStr = AppStrings.of(context);
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(sStr.importDialogTitle),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'https://..., vless://..., happ://..., frierenvpn://...',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(sStr.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(sStr.add),
          ),
        ],
      ),
    );
    if (raw != null && raw.trim().isNotEmpty) {
      await _runImport(raw.trim());
    }
  }

  Future<void> _pasteAndImport() async {
    final sStr = AppStrings.of(context);
    final data = await Clipboard.getData('text/plain');
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(sStr.clipboardEmpty)),
        );
      }
      return;
    }
    await _runImport(text);
  }

  Future<void> _runImport(String raw) async {
    setState(() => _busy = true);
    try {
      await ref.read(vpnControllerProvider).importRawInput(raw);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pingAll() async {
    setState(() => _pinging = true);
    try {
      await ref.read(vpnControllerProvider).pingAllNodes();
    } catch (_) {
    } finally {
      if (mounted) setState(() => _pinging = false);
    }
  }

  Future<void> _pickFastest() async {
    setState(() => _pinging = true);
    try {
      await ref.read(vpnControllerProvider).pickFastestNode();
    } catch (_) {
    } finally {
      if (mounted) setState(() => _pinging = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);
    final settings = ref.watch(settingsProvider).valueOrNull;
    final subs = ref.watch(subscriptionsProvider).valueOrNull ?? [];
    final nodes = ref.watch(allNodesProvider).valueOrNull ?? [];
    final status = ref.watch(vpnStatusProvider).valueOrNull ??
        const VpnStatusDto(state: VpnConnectionState.disconnected);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;

    _syncTimer(status, tickerEnabled);

    final currentTunnelMode = settings?.tunnelMode ?? 'tun';
    if (currentTunnelMode != 'system_proxy' && _lastTunEngine != currentTunnelMode) {
      _lastTunEngine = currentTunnelMode;
    }

    final isConnected = status.state == VpnConnectionState.connected;
    final isTransitioning = status.state == VpnConnectionState.connecting ||
        status.state == VpnConnectionState.disconnecting;
    final activeNode = resolveActiveNode(
      nodes: nodes,
      status: status,
      settings: settings,
    );
    final activeSub = subs.where((s) => s.id == activeNode?.subscriptionId).firstOrNull ??
        subs.firstOrNull;

    final leftPane = _buildControlColumn(
      context,
      tokens: tokens,
      sStr: sStr,
      settings: settings,
      activeSub: activeSub,
      activeNode: activeNode,
      nodesCount: nodes.length,
      status: status,
      isConnected: isConnected,
      isTransitioning: isTransitioning,
    );

    final pingDisplay = settings?.pingDisplay ?? 'ms';
    final isWide = MediaQuery.of(context).size.width >= 860;
    if (!isWide) {
      final filtered = _filterNodes(nodes);
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (subs.isEmpty) ...[
              const NoSubscriptionPromoCard(compact: true),
              const SizedBox(height: 10),
            ],
            leftPane,
            if (subs.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _buildSearchField(sStr)),
                  ..._buildPingAndFastestButtons(tokens, sStr, nodes),
                ],
              ),
              const SizedBox(height: 10),
              ..._buildServerGroupCards(
                tokens: tokens,
                sStr: sStr,
                subs: subs,
                filtered: filtered,
                activeNodeId: activeNode?.id,
                pingDisplay: pingDisplay,
                isConnected: isConnected,
              ),
            ],
          ],
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 400,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
            child: leftPane,
          ),
        ),
        VerticalDivider(width: 1, color: tokens.cardBorder),
        Expanded(
          child: _buildServerPane(
            context,
            tokens: tokens,
            sStr: sStr,
            subs: subs,
            nodes: nodes,
            activeNodeId: activeNode?.id,
            pingDisplay: pingDisplay,
            isConnected: isConnected,
          ),
        ),
      ],
    );
  }

  Widget _buildControlColumn(
    BuildContext context, {
    required FrierenThemeTokens tokens,
    required AppStrings sStr,
    required AppSettingsModel? settings,
    required SubscriptionModel? activeSub,
    required ServerNodeModel? activeNode,
    required int nodesCount,
    required VpnStatusDto status,
    required bool isConnected,
    required bool isTransitioning,
  }) {
    final powerColor = isConnected
        ? tokens.shieldTeal
        : status.state == VpnConnectionState.error
            ? tokens.mimicCrimson
            : tokens.manaViolet;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dur = FrierenMotion.resolve(context, FrierenMotion.standard);
    final glassFill = isDark
        ? const Color(0xFF0E0E0E).withValues(alpha: 0.90)
        : Colors.white.withValues(alpha: 0.92);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. 3D Spotlight Cosmic Command Deck
        ChoreographedSlideIn(
          order: 0,
          child: SpotlightPerspectiveCard(
            borderRadius: BorderRadius.circular(20),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            accentGlow: powerColor,
            backgroundGradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [
                      powerColor.withValues(alpha: isConnected ? 0.14 : 0.05),
                      const Color(0xFF050505).withValues(alpha: 0.88),
                    ]
                  : [
                      powerColor.withValues(alpha: 0.06),
                      Colors.white.withValues(alpha: 0.95),
                    ],
            ),
            borderColor: isConnected
                ? powerColor.withValues(alpha: isDark ? 0.68 : 0.45)
                : status.state == VpnConnectionState.error
                    ? tokens.mimicCrimson.withValues(alpha: 0.68)
                    : tokens.cardBorder,
            boxShadow: isConnected
                ? [
                    BoxShadow(
                      color: powerColor.withValues(alpha: isDark ? 0.22 : 0.10),
                      blurRadius: 34,
                      offset: const Offset(0, 10),
                    ),
                  ]
                : const [],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top active server pill + rolling kinetic elapsed badge
                MotionPressScale(
                  pressedScale: 0.985,
                  onTap: widget.onOpenSubscriptions,
                  child: AnimatedContainer(
                    duration: dur,
                    curve: FrierenMotion.easeOutCrisp,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0E0E0E).withValues(alpha: 0.94)
                          : tokens.subtleSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isConnected
                            ? powerColor.withValues(alpha: 0.45)
                            : tokens.cardBorder,
                      ),
                    ),
                    child: Row(
                      children: [
                        CountryFlagIcon(
                          countryCode: activeNode?.countryCode,
                          width: 26,
                          height: 19,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                activeNode == null
                                    ? sStr.serverNotSelected
                                    : formatServerDisplayName(activeNode.name),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              Builder(
                                builder: (ctx) {
                                  final exitIpAsync = ref.watch(exitIpProvider);
                                  final exitIp = exitIpAsync.valueOrNull;
                                  final baseMeta = activeNode == null
                                      ? sStr.importSubHint
                                      : '${activeNode.protocol.toUpperCase()} • ${activeNode.address}:${activeNode.port}';
                                  if (!isConnected) {
                                    return Text(
                                      baseMeta,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 11, color: tokens.mutedText),
                                    );
                                  }
                                  final ipLabel = exitIp != null
                                      ? 'IP: $exitIp'
                                      : (exitIpAsync.isLoading
                                          ? (sStr.isEn
                                              ? 'Detecting IP...'
                                              : 'Определяю IP...')
                                          : baseMeta);
                                  return GestureDetector(
                                    onTap: exitIp != null
                                        ? () {
                                            Clipboard.setData(
                                                ClipboardData(text: exitIp));
                                            ref
                                                .read(processBannerProvider
                                                    .notifier)
                                                .complete(sStr.isEn
                                                    ? 'IP copied: $exitIp'
                                                    : 'IP скопирован: $exitIp');
                                          }
                                        : () => ref
                                            .read(exitIpProvider.notifier)
                                            .refresh(),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            '${activeNode?.protocol.toUpperCase() ?? ''} • $ipLabel',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontFamily: exitIp != null
                                                  ? 'monospace'
                                                  : null,
                                              fontSize: 11,
                                              color: exitIp != null
                                                  ? tokens.livePulse
                                                  : tokens.mutedText,
                                              fontWeight: exitIp != null
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                            ),
                                          ),
                                        ),
                                        if (exitIp != null) ...[
                                          const SizedBox(width: 4),
                                          Icon(
                                            Icons.copy_rounded,
                                            size: 11,
                                            color: tokens.mutedText,
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        if (isConnected)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: tokens.subtleSurface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 5.5,
                                  height: 5.5,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: tokens.livePulse,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                ValueListenableBuilder<Duration>(
                                  valueListenable: _elapsed,
                                  builder: (_, d, __) => KineticRollText(
                                    value: _formatDuration(d),
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          Icon(Icons.chevron_right_rounded,
                              size: 18, color: tokens.mutedText),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 10),

                // Focal Kinetic Centerpiece: Orbital Portal Reactor + Floating Frieren
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    ManaShieldReactor(
                      state: status.state,
                      busy: _busy,
                      onPressed: _onToggle,
                      size: 132,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Center(
                        child: FrierenMascotHero(
                          state: status.state,
                          hasNodes: nodesCount > 0,
                          vertical: true,
                          spriteSize: 72,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 8),

                // Live Bezier node-flow pipeline (Device -> Mode -> Node -> Net)
                LiveRoutePipeline(
                  state: status.state,
                  serverLabel: activeNode == null
                      ? 'Node'
                      : formatServerDisplayName(activeNode.name),
                  modeLabel: switch (settings?.tunnelMode ?? 'tun') {
                    'system_proxy' => 'Proxy',
                    'xray_tun' => 'Xray TUN',
                    'sing_box' => 'Sing-box',
                    _ => 'TUN',
                  },
                  isEn: sStr.isEn,
                ),

                if (Platform.isWindows ||
                    Platform.isLinux ||
                    Platform.isMacOS) ...[
                  const SizedBox(height: 8),
                  _TunnelModeQuickBar(
                    currentMode: settings?.tunnelMode ?? 'tun',
                    lastTunEngine: _lastTunEngine,
                    isEn: sStr.isEn,
                    onSelectMode: (nextMode) {
                      final activeOrConnecting = isConnected ||
                          status.state == VpnConnectionState.connecting;
                      _switchTunnelMode(nextMode, activeOrConnecting);
                    },
                  ),
                ],

                if (status.state == VpnConnectionState.error &&
                    status.errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tokens.mimicCrimson.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: tokens.mimicCrimson.withValues(alpha: 0.55)),
                    ),
                    child: Text(
                      status.errorMessage!,
                      style:
                          TextStyle(fontSize: 11, color: tokens.mimicCrimson),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 9),

        // 2. Live Oscilloscope Telemetry Strip
        ChoreographedSlideIn(
          order: 1,
          child: _SpeedMetricsStrip(
            tokens: tokens,
            sStr: sStr,
            glassFill: glassFill,
          ),
        ),

        const SizedBox(height: 9),

        // 3. Slim Action Capsules (Routing + Quick Import or Subscription Summary)
        ChoreographedSlideIn(
          order: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MotionPressScale(
                pressedScale: 0.985,
                onTap: widget.onOpenRouting,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: glassFill,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: tokens.cardBorder),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.alt_route_rounded,
                          size: 19, color: tokens.manaViolet),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              sStr.routingAndApps,
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w700),
                            ),
                            Text(
                              settings?.perAppMode == 'off'
                                  ? sStr.routingProfileOff
                                  : sStr.routingProfileMode(
                                      settings?.perAppMode ?? 'off'),
                              style: TextStyle(
                                  fontSize: 11, color: tokens.mutedText),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          size: 18, color: tokens.mutedText),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 9),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                decoration: BoxDecoration(
                  color: glassFill,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: tokens.cardBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.playlist_add_rounded,
                          size: 15,
                          color: tokens.mutedText,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          sStr.addSubscriptionShort,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        Expanded(
                          child: MotionPressScale(
                            pressedScale: 0.96,
                            onTap: _busy ? null : _pasteAndImport,
                            child: Container(
                              padding: EdgeInsets.symmetric(
                                  vertical: activeSub == null ? 10 : 8),
                              decoration: BoxDecoration(
                                color: activeSub == null
                                    ? tokens.manaViolet
                                    : const Color(0xE0141414),
                                borderRadius: BorderRadius.circular(11),
                                border: activeSub == null
                                    ? null
                                    : Border.all(
                                        color: Colors.white
                                            .withValues(alpha: 0.22),
                                      ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.content_paste_rounded,
                                    size: 14,
                                    color: activeSub == null
                                        ? Theme.of(context)
                                            .colorScheme
                                            .onPrimary
                                        : Colors.white,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    sStr.fromClipboard,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: activeSub == null
                                          ? Theme.of(context)
                                              .colorScheme
                                              .onPrimary
                                          : Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: MotionPressScale(
                            pressedScale: 0.96,
                            onTap: _busy ? null : _importFromDialog,
                            child: Container(
                              padding: EdgeInsets.symmetric(
                                  vertical: activeSub == null ? 10 : 8),
                              decoration: BoxDecoration(
                                color: const Color(0xE0141414),
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.22),
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.link_rounded,
                                      size: 14, color: tokens.manaViolet),
                                  const SizedBox(width: 6),
                                  Text(
                                    sStr.enterUrl,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<ServerNodeModel> _filterNodes(List<ServerNodeModel> nodes) {
    if (_search.isEmpty) return nodes;
    return nodes
        .where((n) =>
            n.name.toLowerCase().contains(_search) ||
            n.address.toLowerCase().contains(_search) ||
            n.protocol.toLowerCase().contains(_search))
        .toList();
  }

  Widget _buildSearchField(AppStrings sStr) {
    return TextField(
      onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search_rounded, size: 18),
        hintText: sStr.searchServer,
        isDense: true,
      ),
    );
  }

  List<Widget> _buildPingAndFastestButtons(
    FrierenThemeTokens tokens,
    AppStrings sStr,
    List<ServerNodeModel> nodes,
  ) {
    final btnStyle = IconButton.styleFrom(
      foregroundColor: tokens.mutedText,
      backgroundColor: const Color(0xDC101010),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
    );
    return [
      const SizedBox(width: 6),
      IconButton.outlined(
        tooltip: sStr.pingAll,
        style: btnStyle,
        onPressed: (_pinging || nodes.isEmpty) ? null : _pingAll,
        icon: _pinging
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: tokens.manaViolet,
                ),
              )
            : const Icon(Icons.speed_rounded, size: 18),
      ),
      const SizedBox(width: 6),
      IconButton.outlined(
        tooltip: sStr.selectFastest,
        style: btnStyle,
        onPressed: (_pinging || nodes.isEmpty) ? null : _pickFastest,
        icon: const Icon(Icons.bolt_rounded, size: 18),
      ),
    ];
  }

  List<Widget> _buildServerGroupCards({
    required FrierenThemeTokens tokens,
    required AppStrings sStr,
    required List<SubscriptionModel> subs,
    required List<ServerNodeModel> filtered,
    required int? activeNodeId,
    required String pingDisplay,
    required bool isConnected,
  }) {
    return [
      for (final sub in subs) ...[
        () {
          final isCollapsed = _collapsedSubIds.contains(sub.id);
          final subNodes =
              filtered.where((x) => x.subscriptionId == sub.id).toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ActiveSubSummaryCard(
                sub: sub,
                serverCount: subNodes.length,
                isCollapsed: isCollapsed,
                onToggleCollapse: () => setState(() {
                  if (isCollapsed) {
                    _collapsedSubIds.remove(sub.id);
                  } else {
                    _collapsedSubIds.add(sub.id);
                  }
                }),
                tokens: tokens,
                isRefreshing: _refreshingSubIds.contains(sub.id),
                isPinging: _pingingSubIds.contains(sub.id),
                onPing: () => _pingSub(sub),
                onRefresh: sub.url != null ? () => _refreshSub(sub) : null,
                onDelete: () =>
                    ref.read(vpnControllerProvider).deleteSubscription(sub.id),
              ),
              AnimatedSize(
                duration: FrierenMotion.resolve(context, FrierenMotion.standard),
                curve: FrierenMotion.easeInOutMorph,
                alignment: Alignment.topCenter,
                child: isCollapsed
                    ? const SizedBox(height: 10)
                    : Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final entry in subNodes.asMap().entries) ...[
                              () {
                                final idx = entry.key;
                                final n = entry.value;
                                final isSel = n.id == activeNodeId;
                                return ChoreographedSlideIn(
                                  order: idx.clamp(0, 6),
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 7),
                                    child: MotionPressScale(
                                      pressedScale: 0.985,
                                      onTap: () =>
                                          _selectAndMaybeSwitch(n, isConnected),
                                      child: AnimatedContainer(
                                        duration: FrierenMotion.resolve(
                                            context, FrierenMotion.fast),
                                        curve: FrierenMotion.easeOutCrisp,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 9),
                                        decoration: BoxDecoration(
                                          color: isSel
                                              ? const Color(0xFF171717)
                                              : const Color(0xFF0C0C0C)
                                                  .withValues(alpha: 0.90),
                                          borderRadius:
                                              BorderRadius.circular(13),
                                          border: Border.all(
                                            color: isSel
                                                ? Colors.white.withValues(
                                                    alpha: isConnected
                                                        ? 0.78
                                                        : 0.45)
                                                : tokens.cardBorder,
                                            width: isSel ? 1.2 : 1.0,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            CountryFlagIcon(
                                                countryCode: n.countryCode),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    formatServerDisplayName(
                                                        n.name),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight: isSel
                                                          ? FontWeight.w700
                                                          : FontWeight.w500,
                                                    ),
                                                  ),
                                                  Text(
                                                    sub.hideSettings
                                                        ? n.protocol
                                                            .toUpperCase()
                                                        : '${n.protocol.toUpperCase()} • ${n.address}:${n.port}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: tokens.mutedText,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Tooltip(
                                              message: sStr.isEn
                                                  ? 'Ping server'
                                                  : 'Пинг сервера',
                                              child: InkWell(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                onTap: () => _pingSingleNode(n),
                                                child: _pingingNodeIds
                                                        .contains(n.id)
                                                    ? Container(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                                horizontal: 9,
                                                                vertical: 4),
                                                        decoration:
                                                            BoxDecoration(
                                                          color: tokens
                                                              .subtleSurface,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(8),
                                                          border: Border.all(
                                                            color: tokens
                                                                .cardBorder,
                                                          ),
                                                        ),
                                                        child: const SizedBox(
                                                          width: 12,
                                                          height: 12,
                                                          child:
                                                              CircularProgressIndicator(
                                                            strokeWidth: 1.6,
                                                          ),
                                                        ),
                                                      )
                                                    : (n.lastPingMs != null
                                                        ? _PingPill(
                                                            ms: n.lastPingMs!,
                                                            display:
                                                                pingDisplay,
                                                          )
                                                        : Container(
                                                            padding:
                                                                const EdgeInsets
                                                                    .symmetric(
                                                                    horizontal:
                                                                        8,
                                                                    vertical:
                                                                        4),
                                                            decoration:
                                                                BoxDecoration(
                                                              color: tokens
                                                                  .subtleSurface,
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          8),
                                                              border:
                                                                  Border.all(
                                                                color: tokens
                                                                    .cardBorder,
                                                              ),
                                                            ),
                                                            child: Icon(
                                                              Icons
                                                                  .speed_rounded,
                                                              size: 13,
                                                              color: tokens
                                                                  .mutedText,
                                                            ),
                                                          )),
                                              ),
                                            ),
                                            if (isSel) ...[
                                              const SizedBox(width: 8),
                                              Icon(
                                                Icons.check_circle_rounded,
                                                size: 16,
                                                color: isConnected
                                                    ? tokens.livePulse
                                                    : Colors.white,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }(),
                            ],
                            const SizedBox(height: 6),
                          ],
                        ),
                      ),
              ),
            ],
          );
        }(),
      ],
    ];
  }

  Widget _buildServerPane(
    BuildContext context, {
    required FrierenThemeTokens tokens,
    required AppStrings sStr,
    required List<SubscriptionModel> subs,
    required List<ServerNodeModel> nodes,
    required int? activeNodeId,
    required String pingDisplay,
    required bool isConnected,
  }) {
    final filtered = _filterNodes(nodes);

    return Column(
      children: [
        // Toolbar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: tokens.cardBorder)),
          ),
          child: Row(
            children: [
              Expanded(child: _buildSearchField(sStr)),
              const SizedBox(width: 8),
              Tooltip(
                message: sStr.importSubClipboardHint,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xDC101010),
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.26)),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _busy ? null : _pasteAndImport,
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: Text(sStr.fromClipboard),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: sStr.addSubDialogTitle,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _importFromDialog,
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: Text(sStr.add),
                ),
              ),
              ..._buildPingAndFastestButtons(tokens, sStr, nodes),
            ],
          ),
        ),

        // Server list
        Expanded(
          child: subs.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const _LevitatingThroneHero(),
                          const SizedBox(height: 16),
                          Text(
                            sStr.noSubsAdded.toUpperCase(),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            sStr.noSubsAddedHint,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: tokens.mutedText),
                          ),
                          const SizedBox(height: 20),
                          const NoSubscriptionPromoCard(),
                        ],
                      ),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(14),
                  children: _buildServerGroupCards(
                    tokens: tokens,
                    sStr: sStr,
                    subs: subs,
                    filtered: filtered,
                    activeNodeId: activeNodeId,
                    pingDisplay: pingDisplay,
                    isConnected: isConnected,
                  ),
                ),
        ),
      ],
    );
  }
}

class _ActiveSubSummaryCard extends StatelessWidget {
  final SubscriptionModel sub;
  final int serverCount;
  final bool isCollapsed;
  final VoidCallback onToggleCollapse;
  final FrierenThemeTokens tokens;
  final bool isRefreshing;
  final bool isPinging;
  final VoidCallback? onPing;
  final VoidCallback? onRefresh;
  final Future<void> Function() onDelete;

  const _ActiveSubSummaryCard({
    required this.sub,
    required this.serverCount,
    required this.isCollapsed,
    required this.onToggleCollapse,
    required this.tokens,
    this.isRefreshing = false,
    this.isPinging = false,
    this.onPing,
    this.onRefresh,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final sStr = AppStrings.of(context);
    final gbUnit = sStr.isEn ? 'GB' : 'ГБ';
    final usedGb = (sub.trafficUsed / (1024 * 1024 * 1024)).toStringAsFixed(1);
    final totalStr = sub.trafficTotal > 0
        ? '${(sub.trafficTotal / (1024 * 1024 * 1024)).toStringAsFixed(1)} $gbUnit'
        : sStr.unlimited;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF0E0E0E).withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onToggleCollapse,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: AnimatedRotation(
                    turns: isCollapsed ? -0.25 : 0.0,
                    duration: FrierenMotion.resolve(context, FrierenMotion.fast),
                    curve: FrierenMotion.easeInOutMorph,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: tokens.manaViolet,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: onToggleCollapse,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      sub.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              SubscriptionHeaderActions(
                sub: sub,
                tokens: tokens,
                isRefreshing: isRefreshing,
                isPinging: isPinging,
                onPing: onPing,
                onRefresh: onRefresh,
                onDelete: onDelete,
                iconSize: 16,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 2),
            child: Text(
              '${sStr.trafficLabel} $usedGb $gbUnit / $totalStr',
              style: TextStyle(fontSize: 11, color: tokens.mutedText),
            ),
          ),
          if (!isCollapsed &&
              sub.announceText != null &&
              sub.announceText!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: tokens.subtleSurface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: tokens.cardBorder),
              ),
              child: SelectableText(
                sub.announceText!,
                style: TextStyle(fontSize: 11, color: tokens.mutedText),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SpeedMetricsStrip extends ConsumerWidget {
  final FrierenThemeTokens tokens;
  final AppStrings sStr;
  final Color glassFill;

  const _SpeedMetricsStrip({
    required this.tokens,
    required this.sStr,
    required this.glassFill,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats =
        ref.watch(trafficStatsProvider).valueOrNull ?? const TrafficStatsDto();
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      decoration: BoxDecoration(
        color: glassFill,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _MetricCell(
                  label: sStr.download,
                  speed: '${_formatBytes(stats.rxBps)}/s',
                  total: _formatBytes(stats.rxTotal),
                  color: Colors.white,
                  muted: tokens.mutedText,
                  totalWord: sStr.total,
                ),
              ),
              Container(width: 1, height: 32, color: tokens.cardBorder),
              const SizedBox(width: 14),
              Expanded(
                child: _MetricCell(
                  label: sStr.upload,
                  speed: '${_formatBytes(stats.txBps)}/s',
                  total: _formatBytes(stats.txTotal),
                  color: const Color(0xFFB4B4C0),
                  muted: tokens.mutedText,
                  totalWord: sStr.total,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          CosmicTrafficWave(
            rxBps: stats.rxBps,
            txBps: stats.txBps,
            rxColor: Colors.white,
            txColor: tokens.mutedText,
            height: 30,
          ),
        ],
      ),
    );
  }
}

class _MetricCell extends StatelessWidget {
  final String label;
  final String speed;
  final String total;
  final Color color;
  final Color muted;
  final String totalWord;

  const _MetricCell({
    required this.label,
    required this.speed,
    required this.total,
    required this.color,
    required this.muted,
    this.totalWord = 'Всего',
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: muted)),
        const SizedBox(height: 2),
        KineticRollText(
          value: speed,
          style: TextStyle(
            fontFamily: 'monospace',
            fontWeight: FontWeight.w800,
            fontSize: 15,
            color: color,
          ),
        ),
        Text(
          '$totalWord: $total',
          style: TextStyle(fontSize: 10, color: muted),
        ),
      ],
    );
  }
}

/// Subtle cosmic levitating Frieren throne sprite for the empty state.
class _LevitatingThroneHero extends StatefulWidget {
  const _LevitatingThroneHero();

  @override
  State<_LevitatingThroneHero> createState() => _LevitatingThroneHeroState();
}

class _LevitatingThroneHeroState extends State<_LevitatingThroneHero>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (active) {
      if (_ctrl.status == AnimationStatus.dismissed) _ctrl.forward();
    } else {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, child) {
          final dy = math.sin(_ctrl.value * math.pi * 2) * 7.0;
          return Transform.translate(offset: Offset(0, dy), child: child);
        },
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                tokens.manaViolet.withValues(alpha: isDark ? 0.22 : 0.14),
                tokens.staffGold.withValues(alpha: isDark ? 0.08 : 0.04),
                Colors.transparent,
              ],
            ),
          ),
          child: Image.asset(
            'assets/sprites/frieren_connected_throne.png',
            height: 184,
            cacheWidth: 380,
          ),
        ),
      ),
    );
  }
}

class _TunnelModeQuickBar extends StatefulWidget {
  final String currentMode;
  final String lastTunEngine;
  final bool isEn;
  final ValueChanged<String> onSelectMode;

  const _TunnelModeQuickBar({
    required this.currentMode,
    required this.lastTunEngine,
    required this.isEn,
    required this.onSelectMode,
  });

  @override
  State<_TunnelModeQuickBar> createState() => _TunnelModeQuickBarState();
}

class _TunnelModeQuickBarState extends State<_TunnelModeQuickBar> {
  bool _menuOpen = false;
  final GlobalKey _tunSlotKey = GlobalKey();

  Future<void> _openEngineMenu(String activeTun, FrierenThemeTokens tokens) async {
    final anchorCtx = _tunSlotKey.currentContext ?? context;
    final onSelect = widget.onSelectMode;
    setState(() => _menuOpen = true);
    try {
      final picked = await showFrierenMenu<String>(
        context: anchorCtx,
        minWidth: 256,
        maxWidth: 320,
        alignLeft: true,
        items: [
          FrierenMenuItem<String>(
            value: 'tun',
            label: 'TUN',
            subtitle: widget.isEn
                ? 'gVisor TUN (standard)'
                : 'gVisor TUN (стандартный)',
            icon: Icons.lan_rounded,
            selected: activeTun == 'tun',
            selectedCheckColor: tokens.livePulse,
          ),
          FrierenMenuItem<String>(
            value: 'xray_tun',
            label: 'Xray TUN',
            subtitle: widget.isEn
                ? 'Native Xray TUN (Full-Cone UDP)'
                : 'Нативный Xray TUN (Full-Cone UDP)',
            icon: Icons.bolt_rounded,
            selected: activeTun == 'xray_tun',
            selectedCheckColor: tokens.livePulse,
          ),
          FrierenMenuItem<String>(
            value: 'sing_box',
            label: 'Sing-box',
            subtitle: widget.isEn
                ? 'Sing-box engine (mixed stack)'
                : 'Движок Sing-box (mixed stack)',
            icon: Icons.hub_rounded,
            selected: activeTun == 'sing_box',
            selectedCheckColor: tokens.livePulse,
          ),
        ],
      );
      if (picked != null) {
        onSelect(picked);
      }
    } finally {
      if (mounted) setState(() => _menuOpen = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isProxy = widget.currentMode == 'system_proxy';
    final activeTun = isProxy ? widget.lastTunEngine : widget.currentMode;
    final slideDur = FrierenMotion.resolve(context, FrierenMotion.standard);
    final fastDur = FrierenMotion.resolve(context, FrierenMotion.fast);

    final (tunLabel, tunIcon) = switch (activeTun) {
      'xray_tun' => ('Xray TUN', Icons.bolt_rounded),
      'sing_box' => ('Sing-box', Icons.hub_rounded),
      _ => ('TUN', Icons.lan_rounded),
    };

    return Container(
      height: 42,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF060606) : tokens.subtleSurface,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: tokens.cardBorder),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final halfWidth = constraints.maxWidth / 2;
          return Stack(
            children: [
              // Smooth sliding active pill thumb (matching MotionSegmentedBar)
              AnimatedPositioned(
                duration: slideDur,
                curve: FrierenMotion.easeInOutMorph,
                left: isProxy ? halfWidth : 0,
                top: 0,
                bottom: 0,
                width: halfWidth,
                child: RepaintBoundary(
                  child: Container(
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF171717)
                          : Theme.of(context).cardColor,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: tokens.manaViolet
                            .withValues(alpha: isDark ? 0.55 : 0.35),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: tokens.manaViolet
                              .withValues(alpha: isDark ? 0.14 : 0.08),
                          blurRadius: 12,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  // Left slot: active TUN engine + integrated dropdown trigger
                  Expanded(
                    child: KeyedSubtree(
                      key: _tunSlotKey,
                      child: Row(
                        children: [
                          Expanded(
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  if (isProxy) {
                                    widget.onSelectMode(activeTun);
                                  } else {
                                    _openEngineMenu(activeTun, tokens);
                                  }
                                },
                                child: Center(
                                  child: AnimatedSwitcher(
                                    duration: fastDur,
                                    switchInCurve: FrierenMotion.easeOutCrisp,
                                    switchOutCurve: Curves.easeIn,
                                    transitionBuilder: (child, anim) =>
                                        FadeTransition(
                                      opacity: anim,
                                      child: ScaleTransition(
                                        scale: Tween<double>(
                                                begin: 0.95, end: 1.0)
                                            .animate(anim),
                                        child: child,
                                      ),
                                    ),
                                    child: Row(
                                      key: ValueKey('$activeTun:$isProxy'),
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          tunIcon,
                                          size: 15,
                                          color: !isProxy
                                              ? tokens.manaViolet
                                              : tokens.mutedText,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            tunLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: !isProxy
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                              color: !isProxy
                                                  ? Colors.white
                                                  : tokens.mutedText,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Tooltip(
                            message: widget.isEn
                                ? 'Choose TUN engine'
                                : 'Выбрать движок TUN',
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _openEngineMenu(activeTun, tokens),
                                child: Container(
                                  height: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 9),
                                  decoration: BoxDecoration(
                                    border: Border(
                                      left: BorderSide(
                                        color: !isProxy
                                            ? Colors.white
                                                .withValues(alpha: 0.14)
                                            : Colors.transparent,
                                      ),
                                    ),
                                  ),
                                  child: AnimatedRotation(
                                    turns: _menuOpen ? 0.5 : 0.0,
                                    duration: fastDur,
                                    curve: FrierenMotion.easeOutCrisp,
                                    child: Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      size: 16,
                                      color: !isProxy
                                          ? Colors.white
                                          : tokens.mutedText,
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
                  // Right slot: System Proxy
                  Expanded(
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => widget.onSelectMode('system_proxy'),
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: fastDur,
                            curve: FrierenMotion.easeOutCrisp,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight:
                                  isProxy ? FontWeight.w700 : FontWeight.w500,
                              color: isProxy ? Colors.white : tokens.mutedText,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.http_rounded,
                                  size: 16,
                                  color: isProxy
                                      ? tokens.manaViolet
                                      : tokens.mutedText,
                                ),
                                const SizedBox(width: 6),
                                const Text('Proxy'),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PingPill extends StatelessWidget {
  final int ms;
  final String display;
  const _PingPill({required this.ms, this.display = 'ms'});

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final color = ms <= 0
        ? tokens.mimicCrimson
        : ms < 150
            ? tokens.livePulse
            : tokens.staffGold;
    if (display == 'icon') {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Icon(
          ms > 0 ? Icons.check_circle_rounded : Icons.error_rounded,
          size: 16,
          color: color,
        ),
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.24)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              ms <= 0 ? 'ERR' : '$ms ms',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.refresh_rounded,
              size: 11,
              color: color.withValues(alpha: 0.72),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatDuration(Duration d) {
  final h = d.inHours.toString().padLeft(2, '0');
  final m = (d.inMinutes % 60).toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$h:$m:$s';
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
