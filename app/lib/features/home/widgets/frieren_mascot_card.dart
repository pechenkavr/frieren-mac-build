import 'package:flutter/material.dart';

import '../../../app/l10n/app_strings.dart';
import '../../../app/theme/frieren_theme.dart';
import '../../../core_bridge/dto/models.dart';

/// Compact Frieren status mascot badge + state label (replaces bulky hero boxes).
class FrierenMascotHero extends StatefulWidget {
  final VpnConnectionState state;
  final bool hasNodes;
  final VoidCallback? onTap;

  const FrierenMascotHero({
    super.key,
    required this.state,
    required this.hasNodes,
    this.onTap,
  });

  @override
  State<FrierenMascotHero> createState() => _FrierenMascotHeroState();
}

class _FrierenMascotHeroState extends State<FrierenMascotHero> {
  bool _useThronePose = false;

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
        return tokens.mutedText;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final s = AppStrings.of(context);
    final color = _accent(tokens);
    final path = _assetPath();
    final isJpg = path.endsWith('.jpg');

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        if (widget.state == VpnConnectionState.connected) {
          setState(() => _useThronePose = !_useThronePose);
        }
        widget.onTap?.call();
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: tokens.subtleSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: widget.state == VpnConnectionState.connected
                    ? color.withValues(alpha: 0.6)
                    : tokens.cardBorder,
              ),
            ),
            child: isJpg
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(path, fit: BoxFit.cover, cacheWidth: 180),
                  )
                : Image.asset(path, fit: BoxFit.contain, cacheWidth: 180),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              _caption(s),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: widget.state == VpnConnectionState.disconnected
                    ? Theme.of(context).textTheme.bodyLarge?.color
                    : color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
