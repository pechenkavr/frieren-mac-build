import 'package:flutter/material.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/theme/frieren_motion.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/motion_primitives.dart';
import 'logs_screen.dart';
import 'stats_screen.dart';

/// Unified Diagnostics & Monitor hub combining live traffic telemetry and structured core logs.
class DiagnosticsScreen extends StatefulWidget {
  final int initialTab;
  const DiagnosticsScreen({super.key, this.initialTab = 0});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  late int _tab;
  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 1);
    _pageController = PageController(initialPage: _tab);
  }

  @override
  void didUpdateWidget(covariant DiagnosticsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      _selectTab(widget.initialTab.clamp(0, 1));
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _selectTab(int next) {
    if (next == _tab) return;
    setState(() => _tab = next);
    if (_pageController.hasClients) {
      final dur = FrierenMotion.resolve(context, FrierenMotion.standard);
      if (dur == Duration.zero) {
        _pageController.jumpToPage(next);
      } else {
        _pageController.animateToPage(
          next,
          duration: dur,
          curve: FrierenMotion.easeOutCrisp,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: tokens.cardBorder)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: MotionSegmentedBar(
                labels: [sStr.navStats, sStr.navLogs],
                icons: const [
                  Icons.speed_rounded,
                  Icons.terminal_rounded,
                ],
                selectedIndex: _tab,
                onChanged: _selectTab,
              ),
            ),
          ),
        ),
        Expanded(
          child: PageView(
            controller: _pageController,
            onPageChanged: (idx) {
              if (idx != _tab) setState(() => _tab = idx);
            },
            children: const [
              RepaintBoundary(child: StatsScreen()),
              RepaintBoundary(child: LogsScreen()),
            ],
          ),
        ),
      ],
    );
  }
}
