import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/country_flag.dart';
import '../../core_bridge/dto/models.dart';
import '../import/qr_scanner_screen.dart';
import '../promo/promo_service.dart';
import 'widgets/subscription_actions_menu.dart';

class SubscriptionsScreen extends ConsumerStatefulWidget {
  final VoidCallback onNodeSelected;
  const SubscriptionsScreen({super.key, required this.onNodeSelected});

  @override
  ConsumerState<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends ConsumerState<SubscriptionsScreen> {
  bool _loading = false;
  final Set<int> _refreshingSubIds = {};
  final Set<int> _pingingSubIds = {};
  final Set<int> _pingingNodeIds = {};
  String _search = '';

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
    } catch (_) {
    } finally {
      if (mounted) setState(() => _pingingSubIds.remove(sub.id));
    }
  }

  Future<void> _pingNode(ServerNodeModel node) async {
    if (_pingingNodeIds.contains(node.id)) return;
    setState(() => _pingingNodeIds.add(node.id));
    try {
      await ref.read(vpnControllerProvider).pingSingleNode(node.id);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _pingingNodeIds.remove(node.id));
    }
  }

  Future<void> _importText(String raw) async {
    if (raw.trim().isEmpty) return;
    setState(() => _loading = true);
    try {
      await ref.read(vpnControllerProvider).importRawInput(raw.trim());
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showAddDialog() async {
    final sStr = AppStrings.of(context);
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(sStr.addSubDialogTitle),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'https://..., vless://..., vmess://..., trojan://..., ss://..., frierenvpn://...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(sStr.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(sStr.importWord),
          ),
        ],
      ),
    );
    if (res != null && res.trim().isNotEmpty) {
      await _importText(res);
    }
  }

  Future<void> _pasteFromClipboard() async {
    final clip = await Clipboard.getData('text/plain');
    if (clip?.text == null || clip!.text!.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.of(context).clipboardEmpty)),
        );
      }
      return;
    }
    await _importText(clip.text!);
  }

  Future<void> _importFromFile() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['txt', 'json', 'conf'],
    );
    final path = res?.files.single.path;
    if (path == null) return;
    final content = await File(path).readAsString();
    await _importText(content);
  }

  Future<void> _scanQr() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScannerScreen()),
    );
    if (result != null && result.isNotEmpty) {
      await _importText(result);
    }
  }

  Future<void> _pingAll() async {
    setState(() => _loading = true);
    try {
      await ref.read(vpnControllerProvider).pingAllNodes();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickFastest() async {
    setState(() => _loading = true);
    try {
      final best = await ref.read(vpnControllerProvider).pickFastestNode();
      if (mounted) {
        final isEn = AppStrings.of(context).isEn;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(best == null
                ? (isEn
                    ? 'No reachable server found'
                    : 'Не удалось найти доступный сервер')
                : (isEn
                    ? 'Fastest selected: ${best.name} (${best.lastPingMs} ms)'
                    : 'Выбран самый быстрый: ${best.name} (${best.lastPingMs} ms)')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final subsAsync = ref.watch(subscriptionsProvider);
    final nodesAsync = ref.watch(allNodesProvider);
    final settings = ref.watch(settingsProvider).valueOrNull;
    final status = ref.watch(vpnStatusProvider).valueOrNull;
    final effectiveActiveNodeId = resolveActiveNode(
          nodes: nodesAsync.valueOrNull ?? [],
          status: status,
          settings: settings,
        )?.id ??
        settings?.activeNodeId;
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);

    return Column(
      children: [
        // Top action bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxWidth < 520;
              final showQr = Platform.isAndroid || Platform.isIOS;
              return Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          onChanged: (v) =>
                              setState(() => _search = v.trim().toLowerCase()),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search_rounded),
                            hintText: isCompact
                                ? sStr.searchServer
                                : sStr.searchSubOrCountry,
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        tooltip: sStr.pingAll,
                        style: IconButton.styleFrom(
                          foregroundColor: tokens.mutedText,
                          side: BorderSide(color: tokens.cardBorder),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: _loading ? null : _pingAll,
                        icon: const Icon(Icons.speed_rounded, size: 18),
                      ),
                      const SizedBox(width: 6),
                      IconButton.outlined(
                        tooltip: sStr.autoSelectBest,
                        style: IconButton.styleFrom(
                          foregroundColor: tokens.mutedText,
                          side: BorderSide(color: tokens.cardBorder),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: _loading ? null : _pickFastest,
                        icon: const Icon(Icons.bolt_rounded, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (isCompact) ...[
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _loading ? null : _showAddDialog,
                            icon: const Icon(Icons.add_rounded, size: 17),
                            label: Text(
                              sStr.urlOrUri,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _loading ? null : _pasteFromClipboard,
                            icon: const Icon(Icons.content_paste_rounded, size: 17),
                            label: Text(
                              sStr.fromClipboard,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        if (showQr) ...[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _loading ? null : _scanQr,
                              icon: const Icon(Icons.qr_code_scanner_rounded,
                                  size: 17),
                              label: Text(
                                sStr.qrCode,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _loading ? null : _importFromFile,
                            icon: const Icon(Icons.folder_open_rounded, size: 17),
                            label: Text(
                              sStr.fileWord,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ] else
                    Row(
                      children: [
                        FilledButton.icon(
                          onPressed: _loading ? null : _showAddDialog,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(sStr.urlOrUri),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _loading ? null : _pasteFromClipboard,
                          icon: const Icon(Icons.content_paste_rounded, size: 18),
                          label: Text(sStr.fromClipboard),
                        ),
                        const SizedBox(width: 8),
                        if (showQr) ...[
                          OutlinedButton.icon(
                            onPressed: _loading ? null : _scanQr,
                            icon: const Icon(Icons.qr_code_scanner_rounded,
                                size: 18),
                            label: Text(sStr.qrCode),
                          ),
                          const SizedBox(width: 8),
                        ],
                        OutlinedButton.icon(
                          onPressed: _loading ? null : _importFromFile,
                          icon: const Icon(Icons.folder_open_rounded, size: 18),
                          label: Text(sStr.fileWord),
                        ),
                      ],
                    ),
                  if (_loading) ...[
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(minHeight: 2),
                  ],
                ],
              );
            },
          ),
        ),

        Expanded(
          child: subsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Text('${sStr.isEn ? 'Error' : 'Ошибка'}: $e'),
            ),
            data: (subs) {
              final allNodes = nodesAsync.valueOrNull ?? [];
              if (subs.isEmpty) {
                return ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Center(
                      child: Column(
                        children: [
                          Image.asset(
                            'assets/sprites/frieren_idle.png',
                            height: 190,
                            cacheWidth: 380,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            sStr.noSubsYet,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 320),
                            child: Text(
                              sStr.noSubsYetHint,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.35,
                                color: tokens.mutedText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: const NoSubscriptionPromoCard(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const FrierenPromoBanner(placement: 'empty_state'),
                  ],
                );
              }

              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  const FrierenPromoBanner(placement: 'subs_banner'),
                  const SizedBox(height: 8),
                  for (final sub in subs) ...[
                    _SubscriptionCard(
                      sub: sub,
                      nodes: allNodes
                          .where((n) =>
                              n.subscriptionId == sub.id &&
                              (_search.isEmpty ||
                                  n.name.toLowerCase().contains(_search) ||
                                  n.address.toLowerCase().contains(_search)))
                          .toList(),
                      activeNodeId: effectiveActiveNodeId,
                      pingDisplay: settings?.pingDisplay ?? 'ms',
                      tokens: tokens,
                      isPinging: _pingingSubIds.contains(sub.id),
                      isRefreshing: _refreshingSubIds.contains(sub.id),
                      pingingNodeIds: _pingingNodeIds,
                      initiallyExpanded: subs.length == 1,
                      onPing: () => _pingSub(sub),
                      onPingNode: _pingNode,
                      onRefresh: sub.url == null ? null : () => _refreshSub(sub),
                      onDelete: () => ref
                          .read(vpnControllerProvider)
                          .deleteSubscription(sub.id),
                      onSelectNode: (node) async {
                        await ref.read(settingsProvider.notifier).update({
                          'active_node_id': node.id,
                          'active_subscription_id': node.subscriptionId,
                        });
                        final st = ref.read(vpnStatusProvider).valueOrNull?.state;
                        if (st == VpnConnectionState.connected ||
                            st == VpnConnectionState.connecting) {
                          unawaited(
                            ref
                                .read(vpnControllerProvider)
                                .connectSelected(nodeId: node.id)
                                .catchError((_) {}),
                          );
                        }
                        widget.onNodeSelected();
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SubscriptionCard extends StatelessWidget {
  final SubscriptionModel sub;
  final List<ServerNodeModel> nodes;
  final int? activeNodeId;
  final String pingDisplay;
  final FrierenThemeTokens tokens;
  final bool isPinging;
  final bool isRefreshing;
  final bool initiallyExpanded;
  final VoidCallback? onPing;
  final VoidCallback? onRefresh;
  final Future<void> Function() onDelete;
  final ValueChanged<ServerNodeModel> onSelectNode;
  final Set<int> pingingNodeIds;
  final ValueChanged<ServerNodeModel>? onPingNode;

  const _SubscriptionCard({
    required this.sub,
    required this.nodes,
    required this.activeNodeId,
    required this.pingDisplay,
    required this.tokens,
    this.isPinging = false,
    this.isRefreshing = false,
    this.pingingNodeIds = const {},
    this.initiallyExpanded = false,
    this.onPing,
    this.onPingNode,
    this.onRefresh,
    required this.onDelete,
    required this.onSelectNode,
  });

  @override
  Widget build(BuildContext context) {
    final sStr = AppStrings.of(context);
    final expireText = sub.expiresAt != null && sub.expiresAt! > 0
        ? _formatExpire(sub.expiresAt!, sStr)
        : null;
    final trafficText = sub.trafficTotal > 0
        ? '${_fmtGb(sub.trafficUsed, sStr)} / ${_fmtGb(sub.trafficTotal, sStr)}'
        : (sub.trafficUsed > 0
            ? sStr.usedTraffic(_fmtGb(sub.trafficUsed, sStr))
            : null);
    final progress = sub.trafficTotal > 0
        ? (sub.trafficUsed / sub.trafficTotal).clamp(0.0, 1.0)
        : null;

    final actionsWidget = SubscriptionHeaderActions(
      sub: sub,
      tokens: tokens,
      isPinging: isPinging,
      isRefreshing: isRefreshing,
      onPing: onPing,
      onRefresh: onRefresh,
      onDelete: onDelete,
      iconSize: 18,
    );
    final isCompact = MediaQuery.of(context).size.width < 560;

    return Card(
      key: ValueKey('sub_card_${sub.id}'),
      child: ExpansionTile(
        key: PageStorageKey<String>('sub_expand_${sub.id}'),
        initiallyExpanded: initiallyExpanded,
        controlAffinity: ListTileControlAffinity.leading,
        shape: const Border(),
        title: Row(
          children: [
            Expanded(
              child: Text(
                sub.title,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (sub.isFrierenNative)
              Container(
                margin: const EdgeInsets.only(left: 6),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: tokens.staffGold.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  'Frieren',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: tokens.staffGold,
                  ),
                ),
              ),
            if (sub.hideSettings)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Icon(Icons.lock_outline_rounded,
                    size: 16, color: tokens.manaViolet),
              ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (trafficText != null || expireText != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  [if (trafficText != null) trafficText, if (expireText != null) expireText]
                      .join(' • '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (progress != null) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  color: progress > 0.9 ? tokens.mimicCrimson : tokens.manaViolet,
                ),
              ),
            ],
            if (isCompact) ...[
              const SizedBox(height: 8),
              actionsWidget,
            ],
          ],
        ),
        trailing: isCompact ? null : actionsWidget,
        children: [
          if (sub.announceText != null && sub.announceText!.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: tokens.staffGold.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                sub.announceText!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tokens.staffGold,
                ),
              ),
            ),
          for (final n in nodes)
            ListTile(
              dense: true,
              selected: n.id == activeNodeId,
              selectedTileColor: tokens.manaViolet.withValues(alpha: 0.10),
              leading: Icon(
                n.id == activeNodeId
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: n.id == activeNodeId ? tokens.manaViolet : null,
                size: 20,
              ),
              title: Row(
                children: [
                  CountryFlagIcon(
                    countryCode: n.countryCode,
                    width: 22,
                    height: 15,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      formatServerDisplayName(n.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              subtitle: Text(
                sub.hideSettings
                    ? n.protocol.toUpperCase()
                    : '${n.protocol.toUpperCase()} • ${n.address}:${n.port}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!sub.hideSettings)
                    IconButton(
                      tooltip: sStr.isEn ? 'Copy link' : 'Копировать ссылку',
                      icon: const Icon(Icons.copy_rounded, size: 17),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: n.rawUri));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              sStr.isEn ? 'Link copied' : 'Ссылка скопирована',
                            ),
                          ),
                        );
                      },
                    ),
                  Tooltip(
                    message: sStr.isEn
                        ? 'Tap to test server ping'
                        : 'Нажмите для проверки пинга',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(99),
                      onTap: onPingNode == null || pingingNodeIds.contains(n.id)
                          ? null
                          : () => onPingNode!(n),
                      child: pingingNodeIds.contains(n.id)
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.subtleSurface,
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(color: tokens.cardBorder),
                              ),
                              child: const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.6,
                                ),
                              ),
                            )
                          : (n.lastPingMs != null
                              ? _PingBadge(
                                  ms: n.lastPingMs!,
                                  display: pingDisplay,
                                )
                              : Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tokens.subtleSurface,
                                    borderRadius: BorderRadius.circular(99),
                                    border: Border.all(color: tokens.cardBorder),
                                  ),
                                  child: Icon(
                                    Icons.speed_rounded,
                                    size: 13,
                                    color: tokens.mutedText,
                                  ),
                                )),
                    ),
                  ),
                ],
              ),
              onTap: () => onSelectNode(n),
            ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  String _fmtGb(int bytes, AppStrings sStr) =>
      '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} ${sStr.isEn ? 'GB' : 'ГБ'}';

  String _formatExpire(int unixSec, AppStrings sStr) {
    final dt = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
    return sStr.expiresOn(
      '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}.${dt.year}',
    );
  }
}

class _PingBadge extends StatelessWidget {
  final int ms;
  final String display;
  const _PingBadge({required this.ms, required this.display});

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final ok = ms > 0;
    final color = !ok
        ? tokens.mimicCrimson
        : ms < 150
            ? tokens.shieldTeal
            : tokens.staffGold;

    if (display == 'icon') {
      return Icon(
        ok ? Icons.check_circle_rounded : Icons.error_rounded,
        color: color,
        size: 18,
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: color.withValues(alpha: 0.24)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              ok ? '$ms ms' : 'ERR',
              style: TextStyle(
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
