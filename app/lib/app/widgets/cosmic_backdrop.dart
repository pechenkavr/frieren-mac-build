import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/frieren_motion.dart';
import '../theme/frieren_theme.dart';
import '../../core_bridge/dto/models.dart';

/// Low-memory, zero-GC Monochrome Deep Space & Eclipsed Planet backdrop.
/// Splits static/resize-cached planet & lunar horizon into its own [RepaintBoundary]
/// so 60/120fps star drift allocates ZERO native shaders or Paint objects per frame.
class CosmicManaStage extends StatefulWidget {
  final VpnConnectionState state;
  final int throughputBps;
  final Widget child;

  const CosmicManaStage({
    super.key,
    required this.state,
    required this.throughputBps,
    required this.child,
  });

  @override
  State<CosmicManaStage> createState() => _CosmicManaStageState();
}

class _CosmicManaStageState extends State<CosmicManaStage>
    with TickerProviderStateMixin {
  late final AnimationController _loopCtrl;
  late final AnimationController _warpCtrl;
  final ValueNotifier<Offset> _parallax = ValueNotifier(Offset.zero);
  Offset _pointerTarget = Offset.zero;

  static final List<_StarSeed> _stars = List.generate(96, (i) {
    final rng = math.Random(i * 7919 + 42);
    return _StarSeed(
      angle: rng.nextDouble() * math.pi * 2,
      radiusNorm: 0.05 + rng.nextDouble() * 0.95,
      speed: 0.22 + rng.nextDouble() * 0.78,
      size: 0.55 + rng.nextDouble() * 1.45,
      brightness: 0.32 + rng.nextDouble() * 0.65,
      phase: rng.nextDouble() * math.pi * 2,
    );
  });

  @override
  void initState() {
    super.initState();
    _loopCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 44),
    );
    _warpCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncStateAnimations();
  }

  @override
  void didUpdateWidget(covariant CosmicManaStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      _syncStateAnimations();
    }
  }

  void _syncStateAnimations() {
    final tickerActive = TickerMode.valuesOf(context).enabled;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (!tickerActive || reduced) {
      _loopCtrl.stop();
      _warpCtrl.stop();
      return;
    }

    final isConnecting = widget.state == VpnConnectionState.connecting ||
        widget.state == VpnConnectionState.disconnecting;
    if (isConnecting) {
      if (!_loopCtrl.isAnimating) {
        _loopCtrl.repeat();
      }
      _warpCtrl.animateTo(1.0, curve: FrierenMotion.easeOutCrisp);
    } else {
      // Hold steady starfield in RepaintBoundary during idle/connected to save GPU & battery.
      _loopCtrl.stop();
      _warpCtrl.animateTo(0.0, curve: FrierenMotion.easeInOutMorph);
    }
  }

  @override
  void dispose() {
    _loopCtrl.dispose();
    _warpCtrl.dispose();
    _parallax.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isConnected = widget.state == VpnConnectionState.connected;

    return MouseRegion(
      onHover: (event) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return;
        final size = box.size;
        if (size.width <= 0 || size.height <= 0) return;
        _pointerTarget = Offset(
          ((event.localPosition.dx / size.width) - 0.5) * 2.0,
          ((event.localPosition.dy / size.height) - 0.5) * 2.0,
        );
        _parallax.value = Offset.lerp(_parallax.value, _pointerTarget, 0.14)!;
      },
      onExit: (_) {
        _pointerTarget = Offset.zero;
        _parallax.value = Offset.zero;
      },
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // Layer 1: Zero-allocation monochrome starfield
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_loopCtrl, _warpCtrl, _parallax]),
                  builder: (context, _) => CustomPaint(
                    painter: _StarfieldPainter(
                      time: _loopCtrl.value,
                      warp: _warpCtrl.value,
                      parallax: _parallax.value,
                      isConnected: isConnected,
                      throughputBps: widget.throughputBps,
                      stars: _stars,
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Layer 2: Cached eclipsed planet & lunar horizon (ONLY repaints on resize/connected change!)
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder<Offset>(
                valueListenable: _parallax,
                builder: (context, p, child) => Transform.translate(
                  offset: Offset(p.dx * 14, p.dy * 10),
                  child: child,
                ),
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _CachedPlanetHorizonPainter(isConnected: isConnected),
                  ),
                ),
              ),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

class _StarSeed {
  final double angle;
  final double radiusNorm;
  final double speed;
  final double size;
  final double brightness;
  final double phase;

  const _StarSeed({
    required this.angle,
    required this.radiusNorm,
    required this.speed,
    required this.size,
    required this.brightness,
    required this.phase,
  });
}

class _StarfieldPainter extends CustomPainter {
  final double time;
  final double warp;
  final Offset parallax;
  final bool isConnected;
  final int throughputBps;
  final List<_StarSeed> stars;

  static final Paint _starPaint = Paint()..strokeCap = StrokeCap.round;

  const _StarfieldPainter({
    required this.time,
    required this.warp,
    required this.parallax,
    required this.isConnected,
    required this.throughputBps,
    required this.stars,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.5 + parallax.dx * 16;
    final cy = size.height * 0.45 + parallax.dy * 12;
    final maxR =
        math.sqrt(size.width * size.width + size.height * size.height) * 0.62;
    final tRad = time * math.pi * 2;
    final speedBoost = isConnected && throughputBps > 0
        ? (math.log(throughputBps + 1) / math.log(40 * 1024 * 1024))
            .clamp(0.0, 1.0)
        : 0.0;

    for (final s in stars) {
      final orbitAngle = s.angle + time * math.pi * 2 * 0.12 * s.speed;
      final travel = (s.radiusNorm +
              time * s.speed * (0.60 + warp * 4.5 + speedBoost * 1.4)) %
          1.0;
      final r = (0.05 + travel * 0.95) * maxR;
      final cosA = math.cos(orbitAngle);
      final sinA = math.sin(orbitAngle);
      final px = cx + cosA * r;
      final py = cy + sinA * r;

      if (px < -32 || px > size.width + 32 || py < -32 || py > size.height + 32) {
        continue;
      }

      final twinkle = 0.55 + 0.45 * (0.5 + 0.5 * math.sin(tRad * 4 + s.phase));
      final alpha =
          (s.brightness * twinkle * (0.35 + travel * 0.65)).clamp(0.0, 0.92);
      _starPaint.color = Colors.white.withValues(alpha: alpha);

      final streakLen = (warp * 38.0 + speedBoost * 12.0) * travel * s.speed;
      if (streakLen > 2.2) {
        _starPaint.strokeWidth = s.size * 0.80;
        canvas.drawLine(
          Offset(px - cosA * streakLen, py - sinA * streakLen),
          Offset(px, py),
          _starPaint,
        );
      } else {
        canvas.drawCircle(
          Offset(px, py),
          s.size * (0.7 + 0.3 * twinkle),
          _starPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StarfieldPainter old) {
    return old.time != time ||
        old.warp != warp ||
        old.parallax != parallax ||
        old.isConnected != isConnected ||
        old.throughputBps != throughputBps;
  }
}

/// Static/cached vector artwork for the eclipsed monochrome planet, satellite moon,
/// and lunar horizon arc — repaints ONLY on resize or connection state toggle.
class _CachedPlanetHorizonPainter extends CustomPainter {
  final bool isConnected;
  const _CachedPlanetHorizonPainter({required this.isConnected});

  @override
  void paint(Canvas canvas, Size size) {
    final planetCenter = Offset(size.width * 0.78, size.height * 0.24);
    final planetR = math.min(size.width, size.height) * 0.135;

    final corona = Paint()
      ..shader = ui.Gradient.radial(
        planetCenter + Offset(-planetR * 0.35, -planetR * 0.35),
        planetR * 2.5,
        [
          Colors.white.withValues(alpha: isConnected ? 0.17 : 0.12),
          Colors.white.withValues(alpha: 0.03),
          Colors.transparent,
        ],
        const [0.0, 0.45, 1.0],
      );
    canvas.drawCircle(planetCenter, planetR * 2.5, corona);

    final planetBody = Paint()
      ..shader = ui.Gradient.linear(
        planetCenter + Offset(-planetR * 0.9, -planetR * 0.85),
        planetCenter + Offset(planetR * 0.75, planetR * 0.75),
        const [
          Color(0xFFFFFFFF),
          Color(0xFF808080),
          Color(0xFF141414),
          Color(0xFF000000),
        ],
        const [0.0, 0.28, 0.62, 1.0],
      );
    canvas.drawCircle(planetCenter, planetR, planetBody);

    final moonCenter = planetCenter + Offset(-planetR * 1.48, -planetR * 0.14);
    final moonR = planetR * 0.18;
    canvas.drawCircle(
      moonCenter,
      moonR * 2.6,
      Paint()
        ..shader = ui.Gradient.radial(
          moonCenter,
          moonR * 2.6,
          [Colors.white.withValues(alpha: 0.15), Colors.transparent],
        ),
    );
    canvas.drawCircle(
      moonCenter,
      moonR,
      Paint()
        ..shader = ui.Gradient.linear(
          moonCenter + Offset(-moonR, -moonR),
          moonCenter + Offset(moonR, moonR),
          const [Color(0xFFEAEAF0), Color(0xFF000000)],
        ),
    );

    final horizonR = size.width * 1.45;
    final horizonCenter = Offset(size.width * 0.55, size.height + horizonR * 0.86);
    final horizonHalo = Paint()
      ..shader = ui.Gradient.radial(
        horizonCenter,
        horizonR * 1.04,
        [
          Colors.transparent,
          Colors.white.withValues(alpha: isConnected ? 0.10 : 0.065),
          Colors.transparent,
        ],
        const [0.92, 0.965, 1.0],
      );
    canvas.drawCircle(horizonCenter, horizonR * 1.04, horizonHalo);
    canvas.drawCircle(
      horizonCenter,
      horizonR,
      Paint()..color = const Color(0xFF020203),
    );
    canvas.drawCircle(
      horizonCenter,
      horizonR,
      Paint()
        ..color = Colors.white.withValues(alpha: isConnected ? 0.24 : 0.14)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(covariant _CachedPlanetHorizonPainter old) =>
      old.isConnected != isConnected;
}

/// Animated Bezier node-flow pipeline:
/// Device -> Mode -> Node -> Net, with sleek white/silver/champagne pulses along the spline.
class LiveRoutePipeline extends StatefulWidget {
  final VpnConnectionState state;
  final String serverLabel;
  final String modeLabel;
  final bool isEn;

  const LiveRoutePipeline({
    super.key,
    required this.state,
    required this.serverLabel,
    required this.modeLabel,
    this.isEn = false,
  });

  @override
  State<LiveRoutePipeline> createState() => _LiveRoutePipelineState();
}

class _LiveRoutePipelineState extends State<LiveRoutePipeline>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flowCtrl;

  @override
  void initState() {
    super.initState();
    _flowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant LiveRoutePipeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) _sync();
  }

  void _sync() {
    final active = TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    final flowing = widget.state == VpnConnectionState.connecting;
    if (!active || !flowing) {
      _flowCtrl.stop();
      return;
    }
    _flowCtrl.duration = const Duration(milliseconds: 1400);
    if (!_flowCtrl.isAnimating) _flowCtrl.repeat();
  }

  @override
  void dispose() {
    _flowCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final isConnected = widget.state == VpnConnectionState.connected;
    final isConnecting = widget.state == VpnConnectionState.connecting;
    final accent = isConnected
        ? Colors.white
        : isConnecting
            ? tokens.staffGold
            : widget.state == VpnConnectionState.error
                ? tokens.mimicCrimson
                : tokens.mutedText;

    final nodes = [
      (widget.isEn ? 'Device' : 'Устройство', Icons.devices_rounded),
      (widget.modeLabel.toUpperCase(), Icons.alt_route_rounded),
      (widget.serverLabel, Icons.dns_rounded),
      (widget.isEn ? 'Net' : 'Сеть', Icons.public_rounded),
    ];

    return RepaintBoundary(
      child: SizedBox(
        height: 50,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _flowCtrl,
                builder: (context, _) => CustomPaint(
                  painter: _RouteCablePainter(
                    progress: _flowCtrl.value,
                    active: isConnected || isConnecting,
                    accent: accent,
                    border: tokens.cardBorder,
                  ),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (int i = 0; i < nodes.length; i++)
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0B0B0B).withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: (isConnected || isConnecting) && i >= 1
                              ? accent.withValues(alpha: 0.55)
                              : tokens.cardBorder,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            nodes[i].$2,
                            size: 12,
                            color: isConnected || isConnecting
                                ? accent
                                : tokens.mutedText,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              nodes[i].$1,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: isConnected || isConnecting
                                    ? accent
                                    : tokens.mutedText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RouteCablePainter extends CustomPainter {
  final double progress;
  final bool active;
  final Color accent;
  final Color border;

  static final Paint _trackPaint = Paint()..style = PaintingStyle.stroke;
  static final Paint _glowPaint = Paint();
  static final Paint _dotPaint = Paint();

  const _RouteCablePainter({
    required this.progress,
    required this.active,
    required this.accent,
    required this.border,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final path = Path();
    const steps = 28;
    for (int i = 0; i <= steps; i++) {
      final u = i / steps;
      final x = u * size.width;
      final wave = math.sin(u * math.pi * 3) * (active ? 5.5 : 2.0);
      if (i == 0) {
        path.moveTo(x, y + wave);
      } else {
        path.lineTo(x, y + wave);
      }
    }

    _trackPaint
      ..color = active ? accent.withValues(alpha: 0.34) : border
      ..strokeWidth = active ? 1.6 : 1.0;
    canvas.drawPath(path, _trackPaint);

    if (!active) return;

    _glowPaint.color = accent.withValues(alpha: 0.28);
    _dotPaint.color = accent;
    for (final offset in [0.0, 0.5]) {
      final u = (progress + offset) % 1.0;
      final x = u * size.width;
      final py = y + math.sin(u * math.pi * 3) * 5.5;
      canvas.drawCircle(Offset(x, py), 5.5, _glowPaint);
      canvas.drawCircle(Offset(x, py), 2.4, _dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RouteCablePainter old) {
    return old.progress != progress ||
        old.active != active ||
        old.accent != accent;
  }
}

/// Low-CPU dual-channel monochrome Bezier traffic oscilloscope strip.
/// Stops ticking automatically when throughput is idle (0 B/s) to save memory/CPU.
class CosmicTrafficWave extends StatefulWidget {
  final int rxBps;
  final int txBps;
  final Color rxColor;
  final Color txColor;
  final double height;

  const CosmicTrafficWave({
    super.key,
    required this.rxBps,
    required this.txBps,
    required this.rxColor,
    required this.txColor,
    this.height = 48,
  });

  @override
  State<CosmicTrafficWave> createState() => _CosmicTrafficWaveState();
}

class _CosmicTrafficWaveState extends State<CosmicTrafficWave> {
  final List<double> _rxHistory = List<double>.filled(26, 0.0, growable: true);
  final List<double> _txHistory = List<double>.filled(26, 0.0, growable: true);
  int _version = 0;

  @override
  void didUpdateWidget(covariant CosmicTrafficWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rxBps != widget.rxBps || oldWidget.txBps != widget.txBps) {
      _rxHistory.removeAt(0);
      _rxHistory.add(_norm(widget.rxBps));
      _txHistory.removeAt(0);
      _txHistory.add(_norm(widget.txBps));
      _version++;
    }
  }

  double _norm(int bps) {
    if (bps <= 0) return 0.0;
    return (math.log(bps + 1) / math.log(40 * 1024 * 1024)).clamp(0.08, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: CustomPaint(
          painter: _TrafficWavePainter(
            rxHistory: _rxHistory,
            txHistory: _txHistory,
            version: _version,
            rxColor: widget.rxColor,
            txColor: widget.txColor,
          ),
        ),
      ),
    );
  }
}

class _TrafficWavePainter extends CustomPainter {
  final List<double> rxHistory;
  final List<double> txHistory;
  final int version;
  final Color rxColor;
  final Color txColor;

  static final Paint _basePaint = Paint()
    ..color = const Color(0x18FFFFFF)
    ..strokeWidth = 1.0;
  static final Paint _fillPaint = Paint();
  static final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.8
    ..strokeCap = StrokeCap.round;
  static final Paint _dotPaint = Paint();

  const _TrafficWavePainter({
    required this.rxHistory,
    required this.txHistory,
    required this.version,
    required this.rxColor,
    required this.txColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final baselineY = size.height - 4;
    canvas.drawLine(Offset(0, baselineY), Offset(size.width, baselineY), _basePaint);
    _drawWave(canvas, size, txHistory, txColor, baselineY, fillAlpha: 0.05);
    _drawWave(canvas, size, rxHistory, rxColor, baselineY, fillAlpha: 0.12);
  }

  void _drawWave(
    Canvas canvas,
    Size size,
    List<double> samples,
    Color color,
    double baselineY, {
    required double fillAlpha,
  }) {
    if (samples.length < 2) return;
    final path = Path();
    final fillPath = Path();
    final usableH = size.height - 10;
    final dx = size.width / (samples.length - 1);

    final pts = <Offset>[];
    for (int i = 0; i < samples.length; i++) {
      final amp = math.max(samples[i], 0.02);
      pts.add(Offset(i * dx, baselineY - amp * usableH));
    }

    path.moveTo(pts.first.dx, pts.first.dy);
    fillPath.moveTo(pts.first.dx, baselineY);
    fillPath.lineTo(pts.first.dx, pts.first.dy);

    for (int i = 0; i < pts.length - 1; i++) {
      final midX = (pts[i].dx + pts[i + 1].dx) / 2;
      final midY = (pts[i].dy + pts[i + 1].dy) / 2;
      path.quadraticBezierTo(pts[i].dx, pts[i].dy, midX, midY);
      fillPath.quadraticBezierTo(pts[i].dx, pts[i].dy, midX, midY);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    fillPath.lineTo(pts.last.dx, pts.last.dy);
    fillPath.lineTo(pts.last.dx, baselineY);
    fillPath.close();

    _fillPaint.color = color.withValues(alpha: fillAlpha);
    canvas.drawPath(fillPath, _fillPaint);

    _strokePaint.color = color.withValues(alpha: 0.88);
    canvas.drawPath(path, _strokePaint);

    _dotPaint.color = color;
    canvas.drawCircle(pts.last, 2.5, _dotPaint);
  }

  @override
  bool shouldRepaint(covariant _TrafficWavePainter old) =>
      old.version != version ||
      old.rxColor != rxColor ||
      old.txColor != txColor;
}
