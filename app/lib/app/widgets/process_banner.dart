import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import '../theme/frieren_theme.dart';

/// Floating top-center process status banner that stays visible while any async operation
/// is running and transitions cleanly to success / error before auto-dismissing.
class TopProcessBanner extends ConsumerWidget {
  const TopProcessBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final banner = ref.watch(processBannerProvider);
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final isVisible = banner.stage != ProcessStage.idle;

    Color accent;
    Widget leading;
    switch (banner.stage) {
      case ProcessStage.running:
        accent = tokens.manaViolet;
        leading = SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: accent,
          ),
        );
        break;
      case ProcessStage.success:
        accent = tokens.shieldTeal;
        leading = Icon(Icons.check_circle_outline_rounded,
            size: 16, color: accent);
        break;
      case ProcessStage.error:
        accent = tokens.mimicCrimson;
        leading = Icon(Icons.error_outline_rounded, size: 16, color: accent);
        break;
      case ProcessStage.idle:
        accent = tokens.cardBorder;
        leading = const SizedBox.shrink();
        break;
    }

    return IgnorePointer(
      ignoring: !isVisible,
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 10, left: 16, right: 16),
            child: AnimatedSlide(
              offset: isVisible ? Offset.zero : const Offset(0, -1.4),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: AnimatedOpacity(
                opacity: isVisible ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: Material(
                  color: Colors.transparent,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        color: Theme.of(context).cardColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isVisible
                              ? accent.withValues(alpha: 0.65)
                              : tokens.cardBorder,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? 0.45
                                  : 0.10,
                            ),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          leading,
                          const SizedBox(width: 10),
                          Flexible(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        banner.message,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    if (banner.stage == ProcessStage.running &&
                                        banner.detail != null &&
                                        banner.detail!.isNotEmpty) ...[
                                      const SizedBox(width: 8),
                                      Text(
                                        banner.detail!,
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: tokens.manaViolet,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                if (banner.stage == ProcessStage.running &&
                                    banner.progress != null) ...[
                                  const SizedBox(height: 5),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(99),
                                    child: LinearProgressIndicator(
                                      value: banner.progress,
                                      minHeight: 3,
                                      backgroundColor: tokens.subtleSurface,
                                      valueColor:
                                          AlwaysStoppedAnimation<Color>(accent),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (banner.stage != ProcessStage.running) ...[
                            const SizedBox(width: 8),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => ref
                                  .read(processBannerProvider.notifier)
                                  .dismiss(),
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 14,
                                  color: tokens.mutedText,
                                ),
                              ),
                            ),
                          ],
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
