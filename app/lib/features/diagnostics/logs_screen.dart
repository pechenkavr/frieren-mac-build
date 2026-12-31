import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_motion.dart';
import '../../app/theme/frieren_theme.dart';
import '../../core_bridge/dto/models.dart';
import '../about/app_update_service.dart';

class LogsScreen extends ConsumerStatefulWidget {
  const LogsScreen({super.key});

  @override
  ConsumerState<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends ConsumerState<LogsScreen> {
  static const List<String> _tabKeys = ['all', 'xray', 'tun', 'core', 'error'];
  late final PageController _pageController;
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: 0);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _selectTab(int idx, {bool animate = true}) {
    final clamped = idx.clamp(0, _tabKeys.length - 1);
    setState(() => _tabIndex = clamped);
    if (_pageController.hasClients) {
      if (animate) {
        _pageController.animateToPage(
          clamped,
          duration: FrierenMotion.resolve(context, FrierenMotion.standard),
          curve: FrierenMotion.easeInOutMorph,
        );
      } else {
        _pageController.jumpToPage(clamped);
      }
    }
  }

  Future<void> _exportJson(List<LogEntryDto> entries, AppStrings sStr) async {
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final fileName = 'frieren-logs-$stamp.json';
    final settings = ref.read(settingsProvider).valueOrNull;
    final status = ref.read(vpnStatusProvider).valueOrNull;

    final payload = <String, dynamic>{
      'app_version': FrierenAppMeta.appVersionDisplay,
      'platform': Platform.operatingSystem,
      'tunnel_mode': settings?.tunnelMode ?? 'tun',
      'vpn_state': status?.state.name ?? 'disconnected',
      'server': status?.serverName ?? '',
      'filter_tab': _tabKeys[_tabIndex],
      'exported_at': now.toIso8601String(),
      'count': entries.length,
      'logs': [
        for (final e in entries)
          {
            'timestamp': e.timestamp,
            'time': DateTime.fromMillisecondsSinceEpoch(e.timestamp * 1000)
                .toIso8601String(),
            'level': e.level,
            'source': e.source,
            'message': e.message,
          },
      ],
    };
    final jsonText = const JsonEncoder.withIndent('  ').convert(payload);

    try {
      String? targetPath;
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        targetPath = await FilePicker.platform.saveFile(
          dialogTitle: sStr.isEn ? 'Save logs as JSON' : 'Сохранить логи в JSON',
          fileName: fileName,
          type: FileType.custom,
          allowedExtensions: const ['json'],
        );
        if (targetPath == null || targetPath.trim().isEmpty) return;
      } else {
        final dir = await getExternalStorageDirectory() ??
            await getApplicationDocumentsDirectory();
        targetPath = p.join(dir.path, fileName);
      }
      await File(targetPath).writeAsString(jsonText, flush: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sStr.isEn
                ? 'Logs saved: $targetPath'
                : 'Логи сохранены: $targetPath',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sStr.isEn
                ? 'Failed to save logs: $e'
                : 'Ошибка сохранения логов: $e',
          ),
        ),
      );
    }
  }

  List<LogEntryDto> _filterLogs(List<LogEntryDto> logs, String tabKey) {
    return logs.where((l) {
      switch (tabKey) {
        case 'xray':
          return l.source == 'xray' || l.source == 'sing-box';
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
  }

  @override
  Widget build(BuildContext context) {
    final logs = ref.watch(logsProvider);
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);
    final tabLabels = [
      sStr.logsMain,
      sStr.logsCore,
      sStr.logsTunnel,
      sStr.logsService,
      sStr.logsErrors,
    ];
    final currentFiltered = _filterLogs(logs, _tabKeys[_tabIndex]);
    final isWide = MediaQuery.of(context).size.width >= 600;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: tokens.cardBorder)),
          ),
          child: Row(
            children: [
              if (isWide)
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<int>(
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      segments: [
                        for (int i = 0; i < _tabKeys.length; i++)
                          ButtonSegment(value: i, label: Text(tabLabels[i])),
                      ],
                      selected: {_tabIndex},
                      onSelectionChanged: (s) => _selectTab(s.first),
                    ),
                  ),
                )
              else
                Expanded(
                  child: Container(
                    height: 38,
                    decoration: BoxDecoration(
                      color: tokens.subtleSurface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: tokens.cardBorder),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          icon: Icon(
                            Icons.chevron_left_rounded,
                            size: 20,
                            color: _tabIndex > 0
                                ? tokens.manaViolet
                                : tokens.mutedText.withValues(alpha: 0.35),
                          ),
                          onPressed: _tabIndex > 0
                              ? () => _selectTab(_tabIndex - 1)
                              : null,
                        ),
                        Expanded(
                          child: Center(
                            child: AnimatedSwitcher(
                              duration: FrierenMotion.resolve(
                                  context, FrierenMotion.fast),
                              switchInCurve: FrierenMotion.easeOutCrisp,
                              child: Text(
                                '${tabLabels[_tabIndex]}  (${_tabIndex + 1}/${_tabKeys.length})',
                                key: ValueKey(_tabIndex),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          icon: Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: _tabIndex < _tabKeys.length - 1
                                ? tokens.manaViolet
                                : tokens.mutedText.withValues(alpha: 0.35),
                          ),
                          onPressed: _tabIndex < _tabKeys.length - 1
                              ? () => _selectTab(_tabIndex + 1)
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: sStr.isEn ? 'Export JSON' : 'Скачать JSON',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.download_rounded, size: 19),
                onPressed: currentFiltered.isEmpty
                    ? null
                    : () => _exportJson(currentFiltered, sStr),
              ),
              IconButton(
                tooltip: sStr.copyLogs,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_all_rounded, size: 19),
                onPressed: () {
                  final text = currentFiltered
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
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.delete_sweep_outlined, size: 19),
                onPressed: () => ref.read(logsProvider.notifier).clear(),
              ),
            ],
          ),
        ),
        Expanded(
          child: PageView.builder(
            controller: _pageController,
            itemCount: _tabKeys.length,
            onPageChanged: (idx) => setState(() => _tabIndex = idx),
            itemBuilder: (context, pageIdx) {
              final filtered = _filterLogs(logs, _tabKeys[pageIdx]);
              if (filtered.isEmpty) {
                return Center(
                  child: Text(
                    sStr.logsEmpty,
                    style: TextStyle(color: tokens.mutedText),
                  ),
                );
              }
              return ListView.builder(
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
              );
            },
          ),
        ),
      ],
    );
  }
}
