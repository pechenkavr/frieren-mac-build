import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/l10n/app_strings.dart';
import '../../../app/theme/frieren_motion.dart';
import '../../../app/theme/frieren_theme.dart';
import '../../../app/widgets/motion_primitives.dart';
import '../../../core_bridge/dto/models.dart';

/// Animated Frieren status mascot badge + high-contrast cosmic aura & optional levitation.
class FrierenMascotHero extends StatefulWidget {
  final VpnConnectionState state;
  final bool hasNodes;
  final VoidCallback? onTap;
  final bool vertical;
  final double spriteSize;

  const FrierenMascotHero({
    super.key,
    required this.state,
    required this.hasNodes,
    this.onTap,
    this.vertical = false,
    this.spriteSize = 78,
  });

  @override
  State<FrierenMascotHero> createState() => _FrierenMascotHeroState();
}

class _FrierenMascotHeroState extends State<FrierenMascotHero>
    with SingleTickerProviderStateMixin {
  bool _useThronePose = false;
  late final AnimationController _floatCtrl;

  @override
  void initState() {
    super.initState();
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncFloat();
  }

  @override
  void didUpdateWidget(covariant FrierenMascotHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      _syncFloat();
    }
  }

  void _syncFloat() {
    final active = TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    final shouldFloat = active &&
        (widget.state == VpnConnectionState.connecting ||
            widget.state == VpnConnectionState.disconnecting);
    if (shouldFloat) {
      if (!_floatCtrl.isAnimating) {
        _floatCtrl.repeat();
      }
    } else {
      _floatCtrl.stop();
      _floatCtrl.value = 0;
    }
  }

  @override
  void dispose() {
    _floatCtrl.dispose();
    super.dispose();
  }

  String _assetPath() {
    switch (widget.state) {
      case VpnConnectionState.connected:
        return _useThronePose
            ? 'assets/sprites/frieren_connected_throne.png'
            : 'assets/sprites/frieren_connected_staff.png';
      case VpnConnectionState.connecting:
      case VpnConnectionState.disconnecting:
        return 'assets/sprites/frieren_chibi_smol.jpg';
      case VpnConnectionState.error:
        return 'assets/sprites/frieren_mimic_error.png';
      case VpnConnectionState.disconnected:
        return widget.hasNodes
            ? 'assets/sprites/frieren_idle.png'
            : 'assets/sprites/frieren_sleep.png';
    }
  }

  String _caption(AppStrings s) {
    switch (widget.state) {
      case VpnConnectionState.connected:
        return s.connected;
      case VpnConnectionState.connecting:
        return s.connecting;
      case VpnConnectionState.disconnecting:
        return s.disconnecting;
      case VpnConnectionState.error:
        return s.mimicError;
      case VpnConnectionState.disconnected:
        return widget.hasNodes ? s.disconnected : s.addSubHint;
    }
  }

  Color _accent(FrierenThemeTokens tokens) {
    switch (widget.state) {
      case VpnConnectionState.connected:
        return tokens.shieldTeal;
      case VpnConnectionState.connecting:
      case VpnConnectionState.disconnecting:
        return tokens.staffGold;
      case VpnConnectionState.error:
        return tokens.mimicCrimson;
      case VpnConnectionState.disconnected:
        return tokens.manaViolet;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final s = AppStrings.of(context);
    final accent = _accent(tokens);
    final path = _assetPath();
    final isJpg = path.endsWith('.jpg');
    final isConnected = widget.state == VpnConnectionState.connected;
    final isError = widget.state == VpnConnectionState.error;
    final isDisconnected = widget.state == VpnConnectionState.disconnected;

    final dur = FrierenMotion.resolve(context, FrierenMotion.standard);
    final cacheW = (widget.spriteSize * 4).round();

    final spriteBox = AnimatedBuilder(
      animation: _floatCtrl,
      builder: (context, child) {
        final dy = math.sin(_floatCtrl.value * math.pi * 2) *
            (isConnected ? 4.5 : 2.5);
        return Transform.translate(
          offset: Offset(0, dy),
          child: child,
        );
      },
      child: AnimatedContainer(
        duration: dur,
        curve: FrierenMotion.easeOutCrisp,
        width: widget.spriteSize,
        height: widget.spriteSize,
        padding: EdgeInsets.all(widget.vertical ? 6 : 4),
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF0C0C0C).withValues(alpha: 0.90)
              : tokens.subtleSurface,
          borderRadius: BorderRadius.circular(widget.vertical ? 22 : 16),
          border: Border.all(
            color: isConnected || isError
                ? accent.withValues(alpha: 0.82)
                : tokens.cardBorder,
            width: isConnected ? 1.6 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(
                alpha: isConnected
                    ? (isDark ? 0.30 : 0.16)
                    : (isDark ? 0.10 : 0.04),
              ),
              blurRadius: isConnected ? 24 : 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: AnimatedSwitcher(
          duration: dur,
          switchInCurve: FrierenMotion.easeOutCrisp,
          switchOutCurve: FrierenMotion.easeOutExit,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.86, end: 1.0).animate(anim),
              child: child,
            ),
          ),
          child: isJpg
              ? ClipRRect(
                  key: ValueKey(path),
                  borderRadius:
                      BorderRadius.circular(widget.vertical ? 16 : 11),
                  child: Image.asset(
                    path,
                    fit: BoxFit.cover,
                    cacheWidth: cacheW,
                  ),
                )
              : Image.asset(
                  path,
                  key: ValueKey(path),
                  fit: BoxFit.contain,
                  cacheWidth: cacheW,
                ),
        ),
      ),
    );

    final captionWidget = AnimatedSwitcher(
      duration: FrierenMotion.resolve(context, FrierenMotion.fast),
      switchInCurve: FrierenMotion.easeOutCrisp,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.18),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      child: Text(
        _caption(s),
        key: ValueKey('${_caption(s)}_${widget.state.name}'),
        textAlign: widget.vertical ? TextAlign.center : TextAlign.start,
        style: TextStyle(
          fontSize: widget.vertical ? 20 : 16,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
          color: isDisconnected
              ? Theme.of(context).textTheme.bodyLarge?.color
              : accent,
        ),
      ),
    );

    return MotionPressScale(
      pressedScale: 0.95,
      onTap: () {
        if (isConnected) {
          setState(() => _useThronePose = !_useThronePose);
        }
        widget.onTap?.call();
      },
      child: widget.vertical
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                spriteBox,
                const SizedBox(height: 12),
                captionWidget,
              ],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                spriteBox,
                const SizedBox(width: 14),
                Flexible(child: captionWidget),
              ],
            ),
    );
  }
}
