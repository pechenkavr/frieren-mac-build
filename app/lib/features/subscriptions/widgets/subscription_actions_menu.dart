import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/l10n/app_strings.dart';
import '../../../app/theme/frieren_theme.dart';
import '../../../app/widgets/motion_primitives.dart';
import '../../../core_bridge/dto/models.dart';

/// Unified header action bar for subscription profiles across Home & Subscriptions screens:
/// Telegram, Website, Ping (with spinner), Refresh (with smooth rotation animation), and 3-dots menu.
class SubscriptionHeaderActions extends StatelessWidget {
  final SubscriptionModel sub;
  final FrierenThemeTokens tokens;
  final VoidCallback? onPing;
  final VoidCallback? onRefresh;
  final Future<void> Function() onDelete;
  final bool isPinging;
  final bool isRefreshing;
  final double iconSize;

  const SubscriptionHeaderActions({
    super.key,
    required this.sub,
    required this.tokens,
    this.onPing,
    this.onRefresh,
    required this.onDelete,
    this.isPinging = false,
    this.isRefreshing = false,
    this.iconSize = 17,
  });

  @override
  Widget build(BuildContext context) {
    final sStr = AppStrings.of(context);
    final hasTg = sub.supportUrl != null && sub.supportUrl!.trim().isNotEmpty;
    final hasWeb = sub.webPageUrl != null && sub.webPageUrl!.trim().isNotEmpty;
    Widget compactBtn({
      required String tooltip,
      required VoidCallback? onTap,
      required Widget icon,
    }) {
      return Tooltip(
        message: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            focusColor: Colors.transparent,
            onTap: onTap,
            child: SizedBox(
              width: 26,
              height: 26,
              child: Center(child: icon),
            ),
          ),
        ),
      );
    }

    final buttons = <Widget>[
      if (hasTg)
        compactBtn(
          tooltip: 'Telegram',
          onTap: () => launchUrl(
            Uri.parse(sub.supportUrl!.trim()),
            mode: LaunchMode.externalApplication,
          ),
          icon: Icon(Icons.telegram, size: iconSize, color: tokens.mutedText),
        ),
      if (hasWeb)
        compactBtn(
          tooltip: sStr.isEn ? 'Website' : 'Сайт',
          onTap: () => launchUrl(
            Uri.parse(sub.webPageUrl!.trim()),
            mode: LaunchMode.externalApplication,
          ),
          icon: Icon(Icons.public_rounded, size: iconSize, color: tokens.mutedText),
        ),
      if (onPing != null || isPinging)
        compactBtn(
          tooltip: sStr.isEn ? 'Ping subscription' : 'Пинговать подписку',
          onTap: isPinging ? null : onPing,
          icon: isPinging
              ? SizedBox(
                  width: iconSize - 3,
                  height: iconSize - 3,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: tokens.manaViolet,
                  ),
                )
              : Icon(Icons.speed_rounded, size: iconSize, color: tokens.mutedText),
        ),
      if (onRefresh != null || isRefreshing)
        AnimatedRefreshIconButton(
          tooltip: sStr.refreshSub,
          isRefreshing: isRefreshing,
          onPressed: onRefresh,
          tokens: tokens,
          iconSize: iconSize,
        ),
      SubscriptionActionsMenu(
        sub: sub,
        tokens: tokens,
        onRefresh: isRefreshing ? null : onRefresh,
        onDelete: onDelete,
        iconSize: iconSize,
      ),
    ];

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < buttons.length; i++) ...[
          if (i > 0) const SizedBox(width: 2),
          buttons[i],
        ],
      ],
    );
  }
}

/// Smoothly rotating refresh button indicating active subscription update.
class AnimatedRefreshIconButton extends StatefulWidget {
  final String tooltip;
  final bool isRefreshing;
  final VoidCallback? onPressed;
  final FrierenThemeTokens tokens;
  final double iconSize;
  final BoxConstraints constraints;

  const AnimatedRefreshIconButton({
    super.key,
    required this.tooltip,
    required this.isRefreshing,
    required this.onPressed,
    required this.tokens,
    this.iconSize = 17,
    this.constraints = const BoxConstraints(minWidth: 28, minHeight: 28),
  });

  @override
  State<AnimatedRefreshIconButton> createState() =>
      _AnimatedRefreshIconButtonState();
}

class _AnimatedRefreshIconButtonState extends State<AnimatedRefreshIconButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
    if (widget.isRefreshing) {
      _ctrl.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedRefreshIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isRefreshing && !oldWidget.isRefreshing) {
      _ctrl.repeat();
    } else if (!widget.isRefreshing && oldWidget.isRefreshing) {
      _ctrl.stop();
      _ctrl.reset();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          focusColor: Colors.transparent,
          onTap: widget.isRefreshing ? null : widget.onPressed,
          child: SizedBox(
            width: 26,
            height: 26,
            child: Center(
              child: RotationTransition(
                turns: _ctrl,
                child: Icon(
                  Icons.refresh_rounded,
                  size: widget.iconSize,
                  color: widget.isRefreshing
                      ? widget.tokens.manaViolet
                      : widget.tokens.mutedText,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared three-dots popup menu for subscription profiles across screens.
class SubscriptionActionsMenu extends StatelessWidget {
  final SubscriptionModel sub;
  final FrierenThemeTokens tokens;
  final VoidCallback? onRefresh;
  final Future<void> Function() onDelete;
  final double iconSize;

  const SubscriptionActionsMenu({
    super.key,
    required this.sub,
    required this.tokens,
    this.onRefresh,
    required this.onDelete,
    this.iconSize = 17,
  });

  @override
  Widget build(BuildContext context) {
    final sStr = AppStrings.of(context);
    final hasUrl = sub.url != null && sub.url!.trim().isNotEmpty;
    final hasTg = sub.supportUrl != null && sub.supportUrl!.trim().isNotEmpty;
    final hasWeb = sub.webPageUrl != null && sub.webPageUrl!.trim().isNotEmpty;

    return Builder(
      builder: (btnCtx) => Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          focusColor: Colors.transparent,
          onTap: () async {
            final value = await showFrierenMenu<String>(
              context: btnCtx,
              minWidth: 185,
              items: [
                if (hasUrl)
                  FrierenMenuItem<String>(
                    value: 'copy',
                    icon: Icons.copy_rounded,
                    label: sStr.copySubLink,
                  ),
                if (onRefresh != null)
                  FrierenMenuItem<String>(
                    value: 'refresh',
                    icon: Icons.refresh_rounded,
                    label: sStr.refreshSub,
                  ),
                if (hasTg)
                  const FrierenMenuItem<String>(
                    value: 'telegram',
                    icon: Icons.telegram,
                    label: 'Telegram',
                  ),
                if (hasWeb)
                  FrierenMenuItem<String>(
                    value: 'website',
                    icon: Icons.public_rounded,
                    label: sStr.isEn ? 'Website' : 'Сайт',
                  ),
                const FrierenMenuItem.divider(),
                FrierenMenuItem<String>(
                  value: 'delete',
                  icon: Icons.delete_outline_rounded,
                  label: sStr.deleteSub,
                  color: tokens.mimicCrimson,
                ),
              ],
            );
            if (!context.mounted || value == null) return;
            switch (value) {
              case 'copy':
                if (hasUrl) {
                  await Clipboard.setData(ClipboardData(text: sub.url!.trim()));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(sStr.subLinkCopied)),
                    );
                  }
                }
                break;
              case 'refresh':
                onRefresh?.call();
                break;
              case 'telegram':
                if (hasTg) {
                  await launchUrl(
                    Uri.parse(sub.supportUrl!.trim()),
                    mode: LaunchMode.externalApplication,
                  );
                }
                break;
              case 'website':
                if (hasWeb) {
                  await launchUrl(
                    Uri.parse(sub.webPageUrl!.trim()),
                    mode: LaunchMode.externalApplication,
                  );
                }
                break;
              case 'delete':
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(sStr.deleteSubConfirmTitle),
                    content: Text(sStr.deleteSubConfirmBody(sub.title)),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(sStr.cancel),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: tokens.mimicCrimson,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(sStr.deleteWord),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await onDelete();
                }
                break;
            }
          },
          child: SizedBox(
            width: 26,
            height: 26,
            child: Center(
              child: Icon(Icons.more_vert_rounded,
                  size: iconSize, color: tokens.mutedText),
            ),
          ),
        ),
      ),
    );
  }
}
