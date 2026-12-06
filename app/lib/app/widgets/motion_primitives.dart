import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../theme/frieren_motion.dart';
import '../theme/frieren_theme.dart';
import '../../core_bridge/dto/models.dart';

/// Tactile GPU-composited press & desktop-hover wrapper.
/// Animates [ScaleTransition] without triggering parent layout rebuilds.
class MotionPressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final BorderRadius? borderRadius;
  final bool enabled;

  const MotionPressScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.96,
    this.borderRadius,
    this.enabled = true,
  });

  @override
  State<MotionPressScale> createState() => _MotionPressScaleState();
}

class _MotionPressScaleState extends State<MotionPressScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      value: 1.0,
      lowerBound: 0.88,
      upperBound: 1.05,
    );
    _scale = _ctrl;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _pressDown() {
    if (!widget.enabled || widget.onTap == null) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    _ctrl.animateTo(
      widget.pressedScale,
      duration: FrierenMotion.micro,
      curve: FrierenMotion.easeOutCrisp,
    );
  }

  void _release() {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _ctrl.value = 1.0;
      return;
    }
    final target = _hovered ? 1.02 : 1.0;
    final sim = SpringSimulation(
      FrierenMotion.snappySpring,
      _ctrl.value,
      target,
      0.0,
    );
    _ctrl.animateWith(sim);
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.enabled && widget.onTap != null;
    return MouseRegion(
      cursor: active ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) {
        if (!active) return;
        _hovered = true;
        if (!MediaQuery.disableAnimationsOf(context)) {
          _ctrl.animateTo(
            1.02,
            duration: FrierenMotion.fast,
            curve: FrierenMotion.easeOutCrisp,
          );
        }
      },
      onExit: (_) {
        _hovered = false;
        _release();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active ? widget.onTap : null,
        onLongPress: active ? widget.onLongPress : null,
        onTapDown: active ? (_) => _pressDown() : null,
        onTapUp: active ? (_) => _release() : null,
        onTapCancel: active ? _release : null,
        child: RepaintBoundary(
          child: ScaleTransition(
            scale: _scale,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// High-contrast sliding segmented pill switcher driven by GPU positioning.
class MotionSegmentedBar extends StatelessWidget {
  final List<String> labels;
  final List<IconData>? icons;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  const MotionSegmentedBar({
    super.key,
    required this.labels,
    this.icons,
    required this.selectedIndex,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    assert(labels.isNotEmpty);
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final count = labels.length;
    final dur = FrierenMotion.resolve(context, FrierenMotion.standard);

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
          final segWidth = constraints.maxWidth / count;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: dur,
                curve: FrierenMotion.easeInOutMorph,
                left: segWidth * selectedIndex,
                top: 0,
                bottom: 0,
                width: segWidth,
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
              Row(
                children: [
                  for (int i = 0; i < count; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onChanged(i),
                        child: Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (icons != null && i < icons!.length) ...[
                                Icon(
                                  icons![i],
                                  size: 15,
                                  color: i == selectedIndex
                                      ? tokens.manaViolet
                                      : tokens.mutedText,
                                ),
                                const SizedBox(width: 6),
                              ],
                              Flexible(
                                child: Text(
                                  labels[i],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: i == selectedIndex
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: i == selectedIndex
                                        ? (isDark
                                            ? Colors.white
                                            : tokens.manaViolet)
                                        : tokens.mutedText,
                                  ),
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
          );
        },
      ),
    );
  }
}

/// Authored centerpiece: the cosmic Frieren Mana Shield Portal Reactor.
/// Alive in EVERY state (calm breathing constellation when idle, spinning warp arcs when
/// connecting, luminous emerald telemetry rings + shockwave on connected).
class ManaShieldReactor extends StatefulWidget {
  final VpnConnectionState state;
  final bool busy;
  final VoidCallback? onPressed;
  final double size;

  const ManaShieldReactor({
    super.key,
    required this.state,
    this.busy = false,
    this.onPressed,
    this.size = 152,
  });

  @override
  State<ManaShieldReactor> createState() => _ManaShieldReactorState();
}

class _ManaShieldReactorState extends State<ManaShieldReactor>
    with TickerProviderStateMixin {
  late final AnimationController _orbitCtrl;
  late final AnimationController _pulseCtrl;
  late final AnimationController _shockwaveCtrl;

  @override
  void initState() {
    super.initState();
    _orbitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 9000),
    );
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    _shockwaveCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 980),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimations();
  }

  @override
  void didUpdateWidget(covariant ManaShieldReactor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state || oldWidget.busy != widget.busy) {
      if (widget.state == VpnConnectionState.connected &&
          oldWidget.state != VpnConnectionState.connected &&
          !MediaQuery.disableAnimationsOf(context)) {
        _shockwaveCtrl.forward(from: 0.0);
      }
      _syncAnimations();
    }
  }

  void _syncAnimations() {
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final reduced = MediaQuery.disableAnimationsOf(context);

    if (!tickerEnabled || reduced) {
      _orbitCtrl.stop();
      _pulseCtrl.stop();
      return;
    }

    final isConnecting = widget.busy ||
        widget.state == VpnConnectionState.connecting ||
        widget.state == VpnConnectionState.disconnecting;
    final isConnected = widget.state == VpnConnectionState.connected;

    // Alive in EVERY state: slow celestial rotation at idle, dynamic orbital spin when active!
    _orbitCtrl.duration = isConnecting
        ? const Duration(milliseconds: 1150)
        : isConnected
            ? const Duration(milliseconds: 3600)
            : const Duration(milliseconds: 12000);
    if (!_orbitCtrl.isAnimating) {
      _orbitCtrl.repeat();
    }

    _pulseCtrl.duration = Duration(milliseconds: isConnected ? 1550 : 2600);
    if (!_pulseCtrl.isAnimating) {
      _pulseCtrl.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _orbitCtrl.dispose();
    _pulseCtrl.dispose();
    _shockwaveCtrl.dispose();
    super.dispose();
  }

  Color _stateAccent(FrierenThemeTokens tokens) {
    if (widget.busy ||
        widget.state == VpnConnectionState.connecting ||
        widget.state == VpnConnectionState.disconnecting) {
      return tokens.staffGold;
    }
    switch (widget.state) {
      case VpnConnectionState.connected:
        return tokens.shieldTeal;
      case VpnConnectionState.error:
        return tokens.mimicCrimson;
      default:
        return tokens.manaViolet;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = _stateAccent(tokens);
    final isConnected = widget.state == VpnConnectionState.connected;
    final isTransitioning = widget.busy ||
        widget.state == VpnConnectionState.connecting ||
        widget.state == VpnConnectionState.disconnecting;

    final isDisconnecting = widget.state == VpnConnectionState.disconnecting;
    final canTap = !isDisconnecting && widget.onPressed != null;

    return MotionPressScale(
      pressedScale: 0.91,
      enabled: canTap,
      onTap: !canTap
          ? null
          : () {
              if (!MediaQuery.disableAnimationsOf(context)) {
                _shockwaveCtrl.forward(from: 0.0);
              }
              widget.onPressed?.call();
            },
      child: RepaintBoundary(
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: AnimatedBuilder(
            animation: Listenable.merge([_orbitCtrl, _pulseCtrl, _shockwaveCtrl]),
            builder: (context, child) {
              return CustomPaint(
                painter: _ManaReactorPainter(
                  orbitProgress: _orbitCtrl.value,
                  pulseProgress: _pulseCtrl.value,
                  shockwaveProgress: _shockwaveCtrl.value,
                  accent: accent,
                  secondaryAccent: tokens.staffGold,
                  isDark: isDark,
                  isConnected: isConnected,
                  isTransitioning: isTransitioning,
                  borderBase: tokens.cardBorder,
                ),
                child: Center(child: child),
              );
            },
            child: AnimatedContainer(
              duration: FrierenMotion.resolve(context, FrierenMotion.standard),
              curve: FrierenMotion.easeOutCrisp,
              width: widget.size * 0.50,
              height: widget.size * 0.50,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isConnected
                    ? accent
                    : (isDark ? const Color(0xFF090909) : Colors.white),
                border: Border.all(
                  color: isConnected
                      ? Colors.white.withValues(alpha: 0.65)
                      : accent.withValues(alpha: isTransitioning ? 0.95 : 0.68),
                  width: isConnected ? 2.0 : 1.6,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(
                      alpha: isConnected
                          ? (isDark ? 0.45 : 0.30)
                          : (isTransitioning ? 0.30 : 0.14),
                    ),
                    blurRadius: isConnected ? 30 : 18,
                    spreadRadius: isConnected ? 2 : 0,
                  ),
                ],
              ),
              child: AnimatedSwitcher(
                duration: FrierenMotion.resolve(context, FrierenMotion.fast),
                switchInCurve: FrierenMotion.easeOutCrisp,
                switchOutCurve: FrierenMotion.easeOutExit,
                transitionBuilder: (c, anim) => FadeTransition(
                  opacity: anim,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.84, end: 1.0).animate(anim),
                    child: c,
                  ),
                ),
                child: isTransitioning
                    ? SizedBox(
                        key: const ValueKey('loading'),
                        width: 26,
                        height: 26,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.6,
                          color: accent,
                        ),
                      )
                    : Icon(
                        isConnected
                            ? Icons.shield_rounded
                            : Icons.power_settings_new_rounded,
                        key: ValueKey('icon_${widget.state.name}'),
                        size: 32,
                        color: isConnected
                            ? const Color(0xFF000000)
                            : (isDark ? Colors.white : accent),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ManaReactorPainter extends CustomPainter {
  final double orbitProgress;
  final double pulseProgress;
  final double shockwaveProgress;
  final Color accent;
  final Color secondaryAccent;
  final bool isDark;
  final bool isConnected;
  final bool isTransitioning;
  final Color borderBase;

  static final Paint _wavePaint = Paint()..style = PaintingStyle.stroke;
  static final Paint _haloPaint = Paint()..style = PaintingStyle.stroke;
  static final Paint _tickPaint = Paint()..strokeCap = StrokeCap.round;
  static final Paint _arcPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  static final Paint _satPaint = Paint();

  const _ManaReactorPainter({
    required this.orbitProgress,
    required this.pulseProgress,
    required this.shockwaveProgress,
    required this.accent,
    required this.secondaryAccent,
    required this.isDark,
    required this.isConnected,
    required this.isTransitioning,
    required this.borderBase,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = size.width * 0.47;
    final midR = size.width * 0.37;
    final innerR = size.width * 0.29;
    final spin = orbitProgress * math.pi * 2;

    // 1. Expanding kinetic shockwave on state change or click
    if (shockwaveProgress > 0.0 && shockwaveProgress < 1.0) {
      final waveEased = Curves.easeOutCubic.transform(shockwaveProgress);
      final waveR = innerR + (outerR * 1.18 - innerR) * waveEased;
      _wavePaint
        ..color = accent.withValues(alpha: (1.0 - waveEased) * 0.65)
        ..strokeWidth = (1.0 - waveEased) * 3.5 + 0.5;
      canvas.drawCircle(center, waveR, _wavePaint);
    }

    // 2. Breathing ambient aura ring
    final haloR = outerR - 1 + (pulseProgress * (isConnected ? 5.5 : 3.0));
    _haloPaint
      ..color = accent.withValues(
        alpha: (isConnected ? 0.24 : 0.12) * (1.0 - pulseProgress * 0.45),
      )
      ..strokeWidth = isConnected ? 2.0 : 1.3;
    canvas.drawCircle(center, haloR, _haloPaint);

    // 3. Outer precision compass ticks rotating smoothly
    const tickCount = 36;
    for (int i = 0; i < tickCount; i++) {
      final isMajor = i % 9 == 0;
      final angle = (i / tickCount) * math.pi * 2 + spin * 0.5;
      final len = isMajor ? 7.0 : 3.0;
      final cosA = math.cos(angle);
      final sinA = math.sin(angle);
      _tickPaint
        ..strokeWidth = isMajor ? 1.8 : 1.0
        ..color = accent.withValues(
          alpha: isConnected
              ? (isMajor ? 0.85 : 0.34)
              : (isMajor ? 0.48 : 0.18),
        );
      canvas.drawLine(
        Offset(center.dx + cosA * (outerR - len), center.dy + sinA * (outerR - len)),
        Offset(center.dx + cosA * outerR, center.dy + sinA * outerR),
        _tickPaint,
      );
    }

    // 4. Dual counter-rotating orbital arcs + glowing satellite dot
    _arcPaint
      ..color = accent.withValues(alpha: isConnected || isTransitioning ? 0.92 : 0.52)
      ..strokeWidth = isTransitioning ? 2.8 : 2.0;
    final sweep1 = isTransitioning ? math.pi * 0.95 : (isConnected ? math.pi * 0.65 : math.pi * 0.35);
    final midRect = Rect.fromCircle(center: center, radius: midR);
    canvas.drawArc(midRect, spin - math.pi / 2, sweep1, false, _arcPaint);
    _arcPaint.color = accent.withValues(alpha: 0.30);
    canvas.drawArc(midRect, spin + math.pi / 2, sweep1 * 0.72, false, _arcPaint);

    final satAngle = spin - math.pi / 2 + sweep1;
    _satPaint.color = isConnected ? Colors.white : accent;
    canvas.drawCircle(
      Offset(center.dx + math.cos(satAngle) * midR, center.dy + math.sin(satAngle) * midR),
      isConnected ? 3.2 : 2.5,
      _satPaint,
    );

    _arcPaint
      ..color = (isConnected ? Colors.white : secondaryAccent)
          .withValues(alpha: isConnected || isTransitioning ? 0.55 : 0.22)
      ..strokeWidth = 1.3;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: innerR),
      -spin * 1.4,
      math.pi * 0.55,
      false,
      _arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ManaReactorPainter old) {
    return old.orbitProgress != orbitProgress ||
        old.pulseProgress != pulseProgress ||
        old.shockwaveProgress != shockwaveProgress ||
        old.accent != accent ||
        old.isConnected != isConnected ||
        old.isTransitioning != isTransitioning ||
        old.isDark != isDark;
  }
}

/// Smooth kinetic reveal wrapper for list sections or cards on first mount.
class ChoreographedSlideIn extends StatefulWidget {
  final Widget child;
  final int order;
  final Offset offset;

  const ChoreographedSlideIn({
    super.key,
    required this.child,
    this.order = 0,
    this.offset = const Offset(0, 14),
  });

  @override
  State<ChoreographedSlideIn> createState() => _ChoreographedSlideInState();
}

class _ChoreographedSlideInState extends State<ChoreographedSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: FrierenMotion.morph,
    );
    _opacity = CurvedAnimation(parent: _ctrl, curve: FrierenMotion.easeOutCrisp);
    _slide = Tween<Offset>(
      begin: widget.offset,
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: FrierenMotion.easeOutExpo));

    final delayMs = (widget.order.clamp(0, 6)) * 42;
    if (delayMs == 0) {
      _ctrl.forward();
    } else {
      _delayTimer = Timer(Duration(milliseconds: delayMs), () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, child) => Opacity(
          opacity: _opacity.value,
          child: Transform.translate(
            offset: _slide.value,
            child: child,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

/// 3D perspective glass surface with cursor-tracked volumetric spotlight gradient.
/// Creates the depth & specular glass sweep seen in high-craft motion UIs.
class SpotlightPerspectiveCard extends StatefulWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final Color? borderColor;
  final Color? accentGlow;
  final EdgeInsetsGeometry padding;
  final Gradient? backgroundGradient;
  final List<BoxShadow>? boxShadow;

  const SpotlightPerspectiveCard({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.borderColor,
    this.accentGlow,
    this.padding = const EdgeInsets.all(16),
    this.backgroundGradient,
    this.boxShadow,
  });

  @override
  State<SpotlightPerspectiveCard> createState() =>
      _SpotlightPerspectiveCardState();
}

class _SpotlightPerspectiveCardState extends State<SpotlightPerspectiveCard> {
  Offset? _localNorm;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final spot = _localNorm;
    final glowColor = widget.accentGlow ?? Colors.white;

    final matrix = Matrix4.identity();
    if (!reduced && spot != null) {
      matrix
        ..setEntry(3, 2, 0.0008)
        ..rotateX(-spot.dy * 0.035)
        ..rotateY(spot.dx * 0.035);
    }

    final cardContent = Container(
      decoration: BoxDecoration(
        borderRadius: widget.borderRadius,
        gradient: widget.backgroundGradient,
        color: widget.backgroundGradient == null
            ? const Color(0xFF08080A).withValues(alpha: 0.86)
            : null,
        border: Border.all(
          color: widget.borderColor ?? tokens.cardBorder,
          width: 1.1,
        ),
        boxShadow: widget.boxShadow,
      ),
      child: spot == null
          ? Padding(padding: widget.padding, child: widget.child)
          : ClipRRect(
              borderRadius: widget.borderRadius,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: Alignment(spot.dx, spot.dy),
                            radius: 0.95,
                            colors: [
                              glowColor.withValues(alpha: 0.11),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(padding: widget.padding, child: widget.child),
                ],
              ),
            ),
    );

    return MouseRegion(
      onHover: (e) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return;
        final w = box.size.width;
        final h = box.size.height;
        if (w <= 0 || h <= 0) return;
        setState(() {
          _localNorm = Offset(
            ((e.localPosition.dx / w) - 0.5).clamp(-0.5, 0.5) * 2.0,
            ((e.localPosition.dy / h) - 0.5).clamp(-0.5, 0.5) * 2.0,
          );
        });
      },
      onExit: (_) => setState(() => _localNorm = null),
      child: spot == null
          ? cardContent
          : Transform(
              transform: matrix,
              alignment: Alignment.center,
              child: cardContent,
            ),
    );
  }
}

/// Steady tabular numeric text for live timers, speeds, and counters (zero jitter).
class KineticRollText extends StatelessWidget {
  final String value;
  final TextStyle style;

  const KineticRollText({
    super.key,
    required this.value,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    return Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style.copyWith(
        fontFeatures: [
          const FontFeature.tabularFigures(),
          ...?style.fontFeatures,
        ],
      ),
    );
  }
}

/// Precision Solair-Motion bottom timeline scrubber dock with calibrated tick marks,
/// glowing scrub needle, and illuminated navigation pills.
class SolairScrubberDock extends StatelessWidget {
  final List<(IconData, IconData, String)> items;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final Color? accentColor;

  const SolairScrubberDock({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = accentColor ?? tokens.manaViolet;
    final dur = FrierenMotion.resolve(context, FrierenMotion.standard);
    final count = items.length;

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF040405).withValues(alpha: 0.95)
            : Colors.white.withValues(alpha: 0.96),
        border: Border(top: BorderSide(color: tokens.cardBorder)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Calibrated precision tick ruler + animated glowing needle
              SizedBox(
                height: 16,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final segW = constraints.maxWidth / count;
                    final pinX = segW * (selectedIndex + 0.5);
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _TickRulerPainter(
                              tickColor: tokens.cardBorder,
                              accent: accent,
                              selectedIndex: selectedIndex,
                              count: count,
                            ),
                          ),
                        ),
                        AnimatedPositioned(
                          duration: dur,
                          curve: FrierenMotion.easeInOutMorph,
                          left: pinX - 4,
                          top: 0,
                          bottom: 0,
                          width: 8,
                          child: Column(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white,
                                  boxShadow: [
                                    BoxShadow(
                                      color: accent.withValues(alpha: 0.95),
                                      blurRadius: 8,
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Container(
                                  width: 1.8,
                                  color: Colors.white.withValues(alpha: 0.88),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 6),
              // Illuminated monochrome / surgical-accent pill destinations
              Row(
                children: [
                  for (int i = 0; i < count; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2.5),
                        child: MotionPressScale(
                          pressedScale: 0.94,
                          onTap: () => onSelect(i),
                          child: AnimatedContainer(
                            duration: dur,
                            curve: FrierenMotion.easeInOutMorph,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 6),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(11),
                              gradient: i == selectedIndex
                                  ? LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        accent.withValues(
                                            alpha: isDark ? 0.22 : 0.14),
                                        accent.withValues(
                                            alpha: isDark ? 0.08 : 0.04),
                                      ],
                                    )
                                  : null,
                              color: i == selectedIndex
                                  ? null
                                  : (isDark
                                      ? const Color(0xFF0C0C0C)
                                      : tokens.subtleSurface),
                              border: Border.all(
                                color: i == selectedIndex
                                    ? accent.withValues(alpha: 0.78)
                                    : tokens.cardBorder,
                              ),
                              boxShadow: i == selectedIndex && isDark
                                  ? [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.18),
                                        blurRadius: 12,
                                      ),
                                    ]
                                  : const [],
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  i == selectedIndex
                                      ? items[i].$2
                                      : items[i].$1,
                                  size: 18,
                                  color: i == selectedIndex
                                      ? (isDark ? Colors.white : accent)
                                      : tokens.mutedText,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  items[i].$3,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: i == selectedIndex
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    color: i == selectedIndex
                                        ? (isDark ? Colors.white : accent)
                                        : tokens.mutedText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TickRulerPainter extends CustomPainter {
  final Color tickColor;
  final Color accent;
  final int selectedIndex;
  final int count;

  const _TickRulerPainter({
    required this.tickColor,
    required this.accent,
    required this.selectedIndex,
    required this.count,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const totalTicks = 40;
    final p = Paint()..strokeCap = StrokeCap.round;
    final activeCenter = (selectedIndex + 0.5) / count;

    for (int i = 0; i <= totalTicks; i++) {
      final u = i / totalTicks;
      final x = u * size.width;
      final dist = (u - activeCenter).abs();
      final near = (1.0 - (dist * 5.0)).clamp(0.0, 1.0);
      final isMajor = i % 4 == 0;
      final h = isMajor ? 10.0 : 5.5;
      p
        ..strokeWidth = near > 0.35 ? 1.6 : 1.0
        ..color = Color.lerp(tickColor, accent, near) ?? tickColor;
      canvas.drawLine(
        Offset(x, size.height - h),
        Offset(x, size.height),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TickRulerPainter old) =>
      old.selectedIndex != selectedIndex || old.accent != accent;
}

/// Luminous radial arc progress gauge inspired by Solair Motion dashboards.
class RadialTelemetryRing extends StatelessWidget {
  final double progress; // 0.0 .. 1.0
  final String centerValue;
  final String label;
  final Color color;
  final double size;

  const RadialTelemetryRing({
    super.key,
    required this.progress,
    required this.centerValue,
    required this.label,
    required this.color,
    this.size = 112,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final target = progress.clamp(0.0, 1.0);

    return TweenAnimationBuilder<double>(
      duration: FrierenMotion.resolve(
        context,
        const Duration(milliseconds: 850),
      ),
      curve: Curves.easeInOutCubic,
      tween: Tween<double>(begin: 0, end: target),
      builder: (context, val, _) {
        return SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _RadialArcPainter(
              value: val,
              color: color,
              trackColor: tokens.cardBorder,
              isDark: isDark,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    centerValue,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : color,
                    ),
                  ),
                  Text(
                    label,
                    style: TextStyle(fontSize: 10, color: tokens.mutedText),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RadialArcPainter extends CustomPainter {
  final double value;
  final Color color;
  final Color trackColor;
  final bool isDark;

  const _RadialArcPainter({
    required this.value,
    required this.color,
    required this.trackColor,
    required this.isDark,
  });

  static final Paint _trackPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 7.0;
  static final Paint _glowPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 12.0;
  static final Paint _arcPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 7.0;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.41;
    const startAngle = -math.pi * 0.5;

    _trackPaint.color = trackColor.withValues(alpha: isDark ? 0.85 : 0.6);
    canvas.drawCircle(center, r, _trackPaint);

    if (value > 0.005) {
      final sweep = math.pi * 2 * value;
      _glowPaint.color = color.withValues(alpha: isDark ? 0.22 : 0.14);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: r),
        startAngle,
        sweep,
        false,
        _glowPaint,
      );

      _arcPaint.color = color;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: r),
        startAngle,
        sweep,
        false,
        _arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RadialArcPainter old) =>
      old.value != value || old.color != color;
}

/// Entry for [showFrierenMenu] anchored rounded monochrome popup menus.
class FrierenMenuItem<T> {
  final T? value;
  final String label;
  final IconData? icon;
  final Color? color;
  final bool selected;
  final bool isDivider;

  const FrierenMenuItem({
    required T this.value,
    required this.label,
    this.icon,
    this.color,
    this.selected = false,
  }) : isDivider = false;

  const FrierenMenuItem.divider()
      : value = null,
        label = '',
        icon = null,
        color = null,
        selected = false,
        isDivider = true;
}

/// Anchored, zero-square-focus rounded monochrome popup menu.
Future<T?> showFrierenMenu<T>({
  required BuildContext context,
  required List<FrierenMenuItem<T>> items,
  double minWidth = 152,
}) {
  final box = context.findRenderObject() as RenderBox?;
  final overlay =
      Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return Future.value(null);

  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  final anchorRect = topLeft & box.size;

  return Navigator.of(context, rootNavigator: false).push<T>(
    _FrierenAnchoredMenuRoute<T>(
      anchorRect: anchorRect,
      items: items,
      minWidth: minWidth,
    ),
  );
}

class _FrierenAnchoredMenuRoute<T> extends PopupRoute<T> {
  final Rect anchorRect;
  final List<FrierenMenuItem<T>> items;
  final double minWidth;

  _FrierenAnchoredMenuRoute({
    required this.anchorRect,
    required this.items,
    required this.minWidth,
  });

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 190);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final curve = CurvedAnimation(
      parent: animation,
      curve: FrierenMotion.easeOutCrisp,
      reverseCurve: Curves.easeOut,
    );

    return CustomSingleChildLayout(
      delegate: _AnchoredMenuLayoutDelegate(anchorRect),
      child: FadeTransition(
        opacity: curve,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curve),
          alignment: Alignment.topRight,
          child: IntrinsicWidth(
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: minWidth, maxWidth: 280),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF101010),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.26),
                    width: 1.0,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.78),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final item in items)
                            if (item.isDivider)
                              const Padding(
                                padding: EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 4),
                                child: Divider(
                                    height: 1, color: Color(0xFF2B2B2B)),
                              )
                            else
                              InkWell(
                                borderRadius: BorderRadius.circular(10),
                                hoverColor:
                                    Colors.white.withValues(alpha: 0.09),
                                splashColor:
                                    Colors.white.withValues(alpha: 0.14),
                                highlightColor:
                                    Colors.white.withValues(alpha: 0.06),
                                focusColor: Colors.transparent,
                                onTap: () =>
                                    Navigator.of(context).pop(item.value),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: item.selected
                                        ? Colors.white.withValues(alpha: 0.11)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (item.icon != null) ...[
                                        Icon(
                                          item.icon,
                                          size: 15,
                                          color: item.color ??
                                              const Color(0xFF9A9A9A),
                                        ),
                                        const SizedBox(width: 9),
                                      ],
                                      Flexible(
                                        child: Text(
                                          item.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: item.selected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: item.color ?? Colors.white,
                                          ),
                                        ),
                                      ),
                                      if (item.selected) ...[
                                        const SizedBox(width: 12),
                                        const Icon(
                                          Icons.check_rounded,
                                          size: 15,
                                          color: Colors.white,
                                        ),
                                      ],
                                    ],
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
          ),
        ),
      ),
    );
  }
}

class _AnchoredMenuLayoutDelegate extends SingleChildLayoutDelegate {
  final Rect anchor;
  _AnchoredMenuLayoutDelegate(this.anchor);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return constraints.loosen();
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const margin = 12.0;
    double dx = anchor.right - childSize.width;
    if (dx < margin) dx = anchor.left;
    dx = dx.clamp(
      margin,
      math.max(margin, size.width - childSize.width - margin),
    );

    double dy = anchor.bottom + 6;
    if (dy + childSize.height > size.height - margin) {
      dy = (anchor.top - childSize.height - 6).clamp(
        margin,
        math.max(margin, size.height - childSize.height - margin),
      );
    }
    return Offset(dx, dy);
  }

  @override
  bool shouldRelayout(covariant _AnchoredMenuLayoutDelegate old) =>
      old.anchor != anchor;
}
