import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_theme.dart';

class LogsScreen extends ConsumerStatefulWidget {
  const LogsScreen({super.key});

  @override
  ConsumerState<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends ConsumerState<LogsScreen> {
  String _tab = 'all'; // all | xray | tun | core | error

  @override
  Widget build(BuildContext context) {
    final logs = ref.watch(logsProvider);
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);
    final filtered = logs.where((l) {
      switch (_tab) {
        case 'xray':
          return l.source == 'xray';
        case 'tun':
          return l.source == 'tun';
        case 'core':
          return l.source == 'core' || l.source == 'ipc';
        case 'error':
          return l.level == 'error' || l.level == 'warn';
        default:
          return true;
      }
    }).toList();

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: tokens.cardBorder)),
          ),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<String>(
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: [
                      ButtonSegment(value: 'all', label: Text(sStr.logsMain)),
                      ButtonSegment(value: 'xray', label: Text(sStr.logsCore)),
                      ButtonSegment(value: 'tun', label: Text(sStr.logsTunnel)),
                      ButtonSegment(value: 'core', label: Text(sStr.logsService)),
                      ButtonSegment(value: 'error', label: Text(sStr.logsErrors)),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (s) => setState(() => _tab = s.first),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: sStr.copyLogs,
                icon: const Icon(Icons.copy_all_rounded, size: 19),
                onPressed: () {
                  final text = filtered
                      .map((e) => '[${e.level.toUpperCase()}][${e.source}] ${e.message}')
                      .join('\n');
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(sStr.logsCopied)),
                  );
                },
              ),
              IconButton(
                tooltip: sStr.clearLogs,
                icon: const Icon(Icons.delete_sweep_outlined, size: 19),
                onPressed: () => ref.read(logsProvider.notifier).clear(),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    sStr.logsEmpty,
                    style: TextStyle(color: tokens.mutedText),
                  ),
                )
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
                  itemCount: filtered.length,
                  itemBuilder: (context, idx) {
                    final entry = filtered[filtered.length - 1 - idx];
                    final color = entry.level == 'error'
                        ? tokens.mimicCrimson
                        : entry.level == 'warn'
                            ? tokens.staffGold
                            : tokens.shieldTeal;
                    final dt = DateTime.fromMillisecondsSinceEpoch(
                        entry.timestamp * 1000);
                    final ts =
                        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: SelectableText.rich(
                        TextSpan(
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            height: 1.35,
                          ),
                          children: [
                            TextSpan(
                              text: '[$ts] [${entry.source.toUpperCase()}] ',
                              style: TextStyle(color: color, fontWeight: FontWeight.w700),
                            ),
                            TextSpan(text: entry.message),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
