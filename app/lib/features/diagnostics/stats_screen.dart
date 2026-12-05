import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_motion.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/cosmic_backdrop.dart';
import '../../app/widgets/motion_primitives.dart';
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

    final proxyTotal = stats.rxTotal + stats.txTotal;
    final directTotal = stats.directRxTotal + stats.directTxTotal;
    final allTotal = proxyTotal + directTotal;
    final proxyShare = allTotal > 0 ? (proxyTotal / allTotal).clamp(0.0, 1.0) : 0.0;
    final proxyPct = (proxyShare * 100).round();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        // 1. Hero Radial Telemetry & Session Overview
        ChoreographedSlideIn(
          order: 0,
          child: SpotlightPerspectiveCard(
            accentGlow: tokens.shieldTeal,
            borderColor: status.state == VpnConnectionState.connected
                ? tokens.shieldTeal.withValues(alpha: 0.45)
                : tokens.cardBorder,
            child: Row(
              children: [
                RadialTelemetryRing(
                  progress: proxyShare,
                  centerValue: '$proxyPct%',
                  label: 'PROXY',
                  color: tokens.shieldTeal,
                  size: 108,
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sStr.statsConnectionTime,
                        style: TextStyle(fontSize: 11.5, color: tokens.mutedText),
                      ),
                      const SizedBox(height: 2),
                      KineticRollText(
                        value: _fmtDur(_elapsed),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _StatMiniRow(
                          sStr.statsStartTime, startStr, tokens.mutedText),
                      const SizedBox(height: 4),
                      _StatMiniRow(
                        sStr.statsLocalPorts,
                        status.socksPort != null
                            ? 'SOCKS :${status.socksPort} • HTTP :${status.httpPort}'
                            : '—',
                        tokens.mutedText,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // 2. Live Oscilloscope Throughput Card
        ChoreographedSlideIn(
          order: 1,
          child: SpotlightPerspectiveCard(
            accentGlow: tokens.manaViolet,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sStr.statsProxyThroughput,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: tokens.mutedText,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(sStr.statsDownload,
                              style: TextStyle(
                                  fontSize: 11, color: tokens.mutedText)),
                          KineticRollText(
                            value: '${_fmtBytes(stats.rxBps)}/s',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(sStr.statsUpload,
                              style: TextStyle(
                                  fontSize: 11, color: tokens.mutedText)),
                          KineticRollText(
                            value: '${_fmtBytes(stats.txBps)}/s',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFB4B4C0),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                CosmicTrafficWave(
                  rxBps: stats.rxBps,
                  txBps: stats.txBps,
                  rxColor: Colors.white,
                  txColor: tokens.mutedText,
                  height: 54,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // 3. Proxy vs Direct Volume Bars
        ChoreographedSlideIn(
          order: 2,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _UsageCard(
                  title: sStr.statsProxyUsage,
                  downLabel: sStr.statsDownload,
                  downVal: _fmtBytes(stats.rxTotal),
                  upLabel: sStr.statsUpload,
                  upVal: _fmtBytes(stats.txTotal),
                  ratio: allTotal > 0 ? proxyTotal / allTotal : 0.0,
                  accent: tokens.shieldTeal,
                  tokens: tokens,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _UsageCard(
                  title: sStr.statsDirectUsage,
                  downLabel: sStr.statsDirectDownload,
                  downVal: _fmtBytes(stats.directRxTotal),
                  upLabel: sStr.statsDirectUpload,
                  upVal: _fmtBytes(stats.directTxTotal),
                  ratio: allTotal > 0 ? directTotal / allTotal : 0.0,
                  accent: tokens.staffGold,
                  tokens: tokens,
                ),
              ),
            ],
          ),
        ),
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

class _StatMiniRow extends StatelessWidget {
  final String label;
  final String value;
  final Color muted;
  const _StatMiniRow(this.label, this.value, this.muted);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text('$label: ', style: TextStyle(fontSize: 11.5, color: muted)),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _UsageCard extends StatelessWidget {
  final String title;
  final String downLabel;
  final String downVal;
  final String upLabel;
  final String upVal;
  final double ratio;
  final Color accent;
  final FrierenThemeTokens tokens;

  const _UsageCard({
    required this.title,
    required this.downLabel,
    required this.downVal,
    required this.upLabel,
    required this.upVal,
    required this.ratio,
    required this.accent,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final dur = FrierenMotion.resolve(context, FrierenMotion.morph);
    return SpotlightPerspectiveCard(
      accentGlow: accent,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: tokens.mutedText,
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: Container(
              height: 4,
              width: double.infinity,
              color: tokens.subtleSurface,
              alignment: Alignment.centerLeft,
              child: AnimatedFractionallySizedBox(
                duration: dur,
                curve: FrierenMotion.easeOutExpo,
                widthFactor: ratio.clamp(0.04, 1.0),
                child: Container(color: accent),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _StatMiniRow(downLabel, downVal, tokens.mutedText),
          const SizedBox(height: 4),
          _StatMiniRow(upLabel, upVal, tokens.mutedText),
        ],
      ),
    );
  }
}
