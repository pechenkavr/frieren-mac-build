import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_theme.dart';
import '../../core_bridge/dto/models.dart';

class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  Timer? _timer;
  Duration _elapsed = Duration.zero;
  int? _connectedAt;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _syncTimer(VpnStatusDto status, bool active) {
    if (status.state == VpnConnectionState.connected &&
        status.connectedAt != null) {
      _connectedAt = status.connectedAt;
      if (!active) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      if (_timer == null) {
        _updateElapsedValues();
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) _tick();
        });
      }
    } else {
      _connectedAt = null;
      _timer?.cancel();
      _timer = null;
      if (_elapsed != Duration.zero) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _elapsed = Duration.zero);
        });
      }
    }
  }

  void _updateElapsedValues() {
    if (_connectedAt == null) return;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final next = Duration(seconds: (now - _connectedAt!).clamp(0, 99999999));
    if (next != _elapsed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _elapsed = next);
      });
    }
  }

  void _tick() {
    if (_connectedAt == null) return;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    setState(() => _elapsed =
        Duration(seconds: (now - _connectedAt!).clamp(0, 99999999)));
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(vpnStatusProvider).valueOrNull ??
        const VpnStatusDto(state: VpnConnectionState.disconnected);
    final stats =
        ref.watch(trafficStatsProvider).valueOrNull ?? const TrafficStatsDto();
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncTimer(status, tickerEnabled);

    final startStr = status.connectedAt != null
        ? _fmtTime(DateTime.fromMillisecondsSinceEpoch(status.connectedAt! * 1000))
        : '—';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        _Label(sStr.statsServerSection, tokens),
        _CardGroup(tokens: tokens, children: [
          _StatRow(sStr.statsStartTime, startStr, tokens),
          _StatRow(sStr.statsConnectionTime, _fmtDur(_elapsed), tokens),
          _StatRow(
            sStr.statsLocalPorts,
            status.socksPort != null
                ? 'SOCKS :${status.socksPort} • HTTP :${status.httpPort}'
                : '—',
            tokens,
          ),
        ]),
        const SizedBox(height: 16),
        _Label(sStr.statsProxyThroughput, tokens),
        _CardGroup(tokens: tokens, children: [
          _StatRow(sStr.statsDownload, '${_fmtBytes(stats.rxBps)}/s', tokens),
          _StatRow(sStr.statsUpload, '${_fmtBytes(stats.txBps)}/s', tokens),
        ]),
        const SizedBox(height: 16),
        _Label(sStr.statsProxyUsage, tokens),
        _CardGroup(tokens: tokens, children: [
          _StatRow(sStr.statsDownload, _fmtBytes(stats.rxTotal), tokens),
          _StatRow(sStr.statsUpload, _fmtBytes(stats.txTotal), tokens),
        ]),
        const SizedBox(height: 16),
        _Label(sStr.statsDirectUsage, tokens),
        _CardGroup(tokens: tokens, children: [
          _StatRow(
              sStr.statsDirectDownload, _fmtBytes(stats.directRxTotal), tokens),
          _StatRow(
              sStr.statsDirectUpload, _fmtBytes(stats.directTxTotal), tokens),
        ]),
      ],
    );
  }

  String _fmtTime(DateTime dt) =>
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';

  String _fmtDur(Duration d) =>
      '${d.inHours.toString().padLeft(2, '0')}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  String _fmtBytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    if (b < 1024 * 1024 * 1024) {
      return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

class _Label extends StatelessWidget {
  final String text;
  final FrierenThemeTokens tokens;
  const _Label(this.text, this.tokens);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Text(
        text,
        style: TextStyle(
            fontSize: 12, fontWeight: FontWeight.w600, color: tokens.mutedText),
      ),
    );
  }
}

class _CardGroup extends StatelessWidget {
  final FrierenThemeTokens tokens;
  final List<Widget> children;
  const _CardGroup({required this.tokens, required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1)
              Divider(height: 1, color: tokens.cardBorder),
          ],
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  final String label;
  final String value;
  final FrierenThemeTokens tokens;

  const _StatRow(this.label, this.value, this.tokens);

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      title: Text(label, style: const TextStyle(fontSize: 13)),
      trailing: Text(
        value,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 12,
          color: tokens.mutedText,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
