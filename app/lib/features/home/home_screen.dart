import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/country_flag.dart';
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
  String _search = '';
  Timer? _sessionTimer;
  Duration _elapsed = Duration.zero;
  int? _lastConnectedAt;

  @override
  void dispose() {
    _sessionTimer?.cancel();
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
      if (_elapsed != Duration.zero) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _elapsed = Duration.zero);
        });
      }
    }
  }

  void _updateElapsed() {
    final started = _lastConnectedAt;
    if (started == null) return;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final diff = (nowSec - started).clamp(0, 99999999);
    setState(() => _elapsed = Duration(seconds: diff));
  }

  Future<void> _onToggle() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(vpnControllerProvider).toggleConnection();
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
      try {
        await ref.read(vpnControllerProvider).connectSelected(nodeId: node.id);
      } catch (_) {}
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

    final activeNode = nodes.where((n) => n.id == settings?.activeNodeId).firstOrNull ??
        nodes.firstOrNull;
    final activeSub = subs.where((s) => s.id == activeNode?.subscriptionId).firstOrNull ??
        subs.firstOrNull;
    final isConnected = status.state == VpnConnectionState.connected;
    final isTransitioning = status.state == VpnConnectionState.connecting ||
        status.state == VpnConnectionState.disconnecting;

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
          width: 370,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Connection Control Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FrierenMascotHero(
                        state: status.state,
                        hasNodes: nodesCount > 0,
                      ),
                    ),
                    const SizedBox(width: 12),
                    InkWell(
                      onTap: (_busy || isTransitioning) ? null : _onToggle,
                      borderRadius: BorderRadius.circular(99),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isConnected
                              ? powerColor
                              : tokens.subtleSurface,
                          border: Border.all(
                            color: powerColor,
                            width: 2,
                          ),
                        ),
                        child: (_busy || isTransitioning)
                            ? Padding(
                                padding: const EdgeInsets.all(14),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: isConnected ? Colors.white : powerColor,
                                ),
                              )
                            : Icon(
                                Icons.power_settings_new_rounded,
                                size: 26,
                                color: isConnected ? Colors.white : powerColor,
                              ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Divider(height: 1, color: tokens.cardBorder),
                const SizedBox(height: 12),

                // Active Node + Session Timer
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: widget.onOpenSubscriptions,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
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
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                activeNode == null
                                    ? sStr.importSubHint
                                    : '${activeNode.protocol.toUpperCase()} • ${activeNode.address}:${activeNode.port}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: tokens.mutedText),
                              ),
                            ],
                          ),
                        ),
                        if (isConnected)
                          Text(
                            _formatDuration(_elapsed),
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: tokens.shieldTeal,
                            ),
                          )
                        else if (MediaQuery.of(context).size.width < 860)
                          Icon(Icons.chevron_right_rounded,
                              size: 18, color: tokens.mutedText),
                      ],
                    ),
                  ),
                ),

                if (status.state == VpnConnectionState.error &&
                    status.errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tokens.mimicCrimson.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: tokens.mimicCrimson.withValues(alpha: 0.35)),
                    ),
                    child: Text(
                      status.errorMessage!,
                      style: TextStyle(fontSize: 11, color: tokens.mimicCrimson),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 10),

        // Tunnel Mode (Windows) + Traffic Speed Row
        if (Platform.isWindows) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  Text(
                    sStr.modeLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: tokens.mutedText,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SegmentedButton<String>(
                      style: ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      segments: const [
                        ButtonSegment(value: 'tun', label: Text('TUN')),
                        ButtonSegment(value: 'system_proxy', label: Text('Proxy')),
                      ],
                      selected: {settings?.tunnelMode ?? 'tun'},
                      onSelectionChanged: (sel) => ref
                          .read(settingsProvider.notifier)
                          .update({'tunnel_mode': sel.first}),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],

        // Speed Strip (isolated Consumer so 1s traffic ticks never rebuild the server list)
        _SpeedMetricsStrip(tokens: tokens, sStr: sStr),

        const SizedBox(height: 10),

        // Quick Routing Card
        Card(
          child: ListTile(
            dense: true,
            leading: Icon(Icons.alt_route_rounded, size: 19, color: tokens.manaViolet),
            title: Text(sStr.routingAndApps,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            subtitle: Text(
              settings?.perAppMode == 'off'
                  ? sStr.routingProfileOff
                  : sStr.routingProfileMode(settings?.perAppMode ?? 'off'),
              style: TextStyle(fontSize: 11, color: tokens.mutedText),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            onTap: widget.onOpenRouting,
          ),
        ),

        if (activeSub != null) ...[
          const SizedBox(height: 10),
          _ActiveSubSummaryCard(
            sub: activeSub,
            tokens: tokens,
            isRefreshing: _refreshingSubIds.contains(activeSub.id),
            isPinging: _pingingSubIds.contains(activeSub.id),
            onRefresh: activeSub.url == null ? null : () => _refreshSub(activeSub),
            onPing: () => _pingSub(activeSub),
            onDelete: () => ref
                .read(vpnControllerProvider)
                .deleteSubscription(activeSub.id),
          ),
        ] else ...[
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    sStr.quickImport,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _pasteAndImport,
                          icon: const Icon(Icons.content_paste_rounded, size: 16),
                          label: Text(sStr.fromClipboard),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _importFromDialog,
                          icon: const Icon(Icons.link_rounded, size: 16),
                          label: Text(sStr.enterUrl),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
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
      side: BorderSide(color: tokens.cardBorder),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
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
        Padding(
          padding: const EdgeInsets.only(bottom: 6, top: 4),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        sub.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${filtered.where((n) => n.subscriptionId == sub.id).length} ${sStr.serversShort}',
                      style: TextStyle(fontSize: 11, color: tokens.mutedText),
                    ),
                  ],
                ),
              ),
              SubscriptionHeaderActions(
                sub: sub,
                tokens: tokens,
                isRefreshing: _refreshingSubIds.contains(sub.id),
                isPinging: _pingingSubIds.contains(sub.id),
                onPing: () => _pingSub(sub),
                onRefresh: sub.url != null ? () => _refreshSub(sub) : null,
                onDelete: () =>
                    ref.read(vpnControllerProvider).deleteSubscription(sub.id),
                iconSize: 17,
              ),
            ],
          ),
        ),
        Card(
          child: Column(
            children: [
              for (final n
                  in filtered.where((x) => x.subscriptionId == sub.id)) ...[
                ListTile(
                  dense: true,
                  selected: n.id == activeNodeId,
                  selectedTileColor: tokens.manaViolet.withValues(alpha: 0.08),
                  leading: CountryFlagIcon(countryCode: n.countryCode),
                  title: Text(
                    formatServerDisplayName(n.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: n.id == activeNodeId
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    sub.hideSettings
                        ? n.protocol.toUpperCase()
                        : '${n.protocol.toUpperCase()} • ${n.address}:${n.port}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: tokens.mutedText,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (n.lastPingMs != null)
                        _PingPill(ms: n.lastPingMs!, display: pingDisplay),
                      if (n.id == activeNodeId) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.check_circle_rounded,
                          size: 17,
                          color:
                              isConnected ? tokens.shieldTeal : tokens.manaViolet,
                        ),
                      ],
                    ],
                  ),
                  onTap: () => _selectAndMaybeSwitch(n, isConnected),
                ),
                Divider(height: 1, color: tokens.cardBorder),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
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
              OutlinedButton.icon(
                onPressed: _busy ? null : _pasteAndImport,
                icon: const Icon(Icons.content_paste_rounded, size: 16),
                label: Text(sStr.fromClipboard),
              ),
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: _busy ? null : _importFromDialog,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(sStr.add),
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
                          Image.asset(
                            'assets/sprites/frieren_connected_throne.png',
                            height: 190,
                            cacheWidth: 380,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            sStr.noSubsAdded,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            sStr.noSubsAddedHint,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: tokens.mutedText),
                          ),
                          const SizedBox(height: 18),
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
  final FrierenThemeTokens tokens;
  final bool isRefreshing;
  final bool isPinging;
  final VoidCallback? onPing;
  final VoidCallback? onRefresh;
  final Future<void> Function() onDelete;

  const _ActiveSubSummaryCard({
    required this.sub,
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

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    sub.title,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                SubscriptionHeaderActions(
                  sub: sub,
                  tokens: tokens,
                  isRefreshing: isRefreshing,
                  isPinging: isPinging,
                  onPing: onPing,
                  onRefresh: onRefresh,
                  onDelete: onDelete,
                  iconSize: 17,
                ),
              ],
            ),
            Text(
              '${sStr.trafficLabel} $usedGb $gbUnit / $totalStr',
              style: TextStyle(fontSize: 11, color: tokens.mutedText),
            ),
            if (sub.announceText != null && sub.announceText!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: tokens.subtleSurface,
                  borderRadius: BorderRadius.circular(8),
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
      ),
    );
  }
}

class _SpeedMetricsStrip extends ConsumerWidget {
  final FrierenThemeTokens tokens;
  final AppStrings sStr;

  const _SpeedMetricsStrip({
    required this.tokens,
    required this.sStr,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats =
        ref.watch(trafficStatsProvider).valueOrNull ?? const TrafficStatsDto();
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: _MetricCell(
                label: sStr.download,
                speed: '${_formatBytes(stats.rxBps)}/s',
                total: _formatBytes(stats.rxTotal),
                color: tokens.shieldTeal,
                muted: tokens.mutedText,
                totalWord: sStr.total,
              ),
            ),
            Container(width: 1, height: 34, color: tokens.cardBorder),
            const SizedBox(width: 14),
            Expanded(
              child: _MetricCell(
                label: sStr.upload,
                speed: '${_formatBytes(stats.txBps)}/s',
                total: _formatBytes(stats.txTotal),
                color: tokens.manaViolet,
                muted: tokens.mutedText,
                totalWord: sStr.total,
              ),
            ),
          ],
        ),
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
        Text(
          speed,
          style: TextStyle(
            fontFamily: 'monospace',
            fontWeight: FontWeight.w700,
            fontSize: 14,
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
            ? tokens.shieldTeal
            : tokens.staffGold;
    if (display == 'icon') {
      return Icon(
        ms > 0 ? Icons.check_circle_rounded : Icons.error_rounded,
        size: 16,
        color: color,
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        ms <= 0 ? 'ERR' : '$ms ms',
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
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
