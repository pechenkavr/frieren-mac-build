import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/motion_primitives.dart';
import '../../core_bridge/dto/models.dart';

class RoutingScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const RoutingScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<RoutingScreen> createState() => _RoutingScreenState();
}

class _RoutingScreenState extends ConsumerState<RoutingScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  List<RoutingProfileModel> _profiles = [];
  RoutingProfileModel? _selectedProfile;
  List<RoutingRuleModel> _rules = [];
  bool _editUnlocked = false;

  List<InstalledAppInfo> _installedApps = [];
  Set<String> _selectedAppIds = {};
  String _appSearch = '';
  bool _loadingApps = false;
  bool _appsLoaded = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    )..addListener(() {
        if (mounted && !_tabs.indexIsChanging) {
          if (_tabs.index == 1 && !_appsLoaded) {
            _loadApps();
          }
          setState(() {});
        }
      });
    _loadRouting();
    if (_tabs.index == 1) {
      _loadApps();
    }
  }

  @override
  void didUpdateWidget(covariant RoutingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      final target = widget.initialTab.clamp(0, 1);
      _tabs.animateTo(target);
      if (target == 1 && !_appsLoaded) {
        _loadApps();
      }
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _loadRouting() async {
    final db = ref.read(databaseProvider);
    final settings = await db.getSettings();
    final profiles =
        await db.getRoutingProfiles(subscriptionId: settings.activeSubscriptionId);
    if (profiles.isEmpty) {
      if (mounted) {
        setState(() {
          _profiles = const [];
          _selectedProfile = null;
          _rules = const [];
          _editUnlocked = false;
        });
      }
      return;
    }
    final active = profiles.where((p) => p.isActive).firstOrNull ?? profiles.first;
    final rules = await db.getRulesForProfile(active.id);
    if (mounted) {
      setState(() {
        _profiles = profiles;
        _selectedProfile = active;
        _rules = rules;
        _editUnlocked = false;
      });
    }
  }

  Future<void> _loadApps() async {
    setState(() => _loadingApps = true);
    try {
      final db = ref.read(databaseProvider);
      final settings = await db.getSettings();
      final platform = currentPlatformKey();
      final mode = settings.perAppMode == 'off' ? 'bypass' : settings.perAppMode;
      final selected = await db.getSelectedPerAppIdentifiers(platform, mode);
      final apps = await ref.read(backendProvider).getInstalledApps();
      if (mounted) {
        setState(() {
          _installedApps = apps;
          _selectedAppIds = selected.toSet();
          _appsLoaded = true;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingApps = false);
    }
  }

  Future<void> _toggleEditUnlock() async {
    if (_editUnlocked) {
      setState(() => _editUnlocked = false);
      return;
    }
    final s = AppStrings.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.routingWarningTitle),
        content: Text(s.routingWarningBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.isEn ? 'Cancel' : 'Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.unlockEditing),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      setState(() => _editUnlocked = true);
    }
  }

  Future<void> _confirmDeleteRule(RoutingRuleModel r) async {
    final s = AppStrings.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isEn ? 'Delete rule?' : 'Удалить правило?'),
        content: Text('${r.action.toUpperCase()}: ${r.ruleType} = ${r.value}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.isEn ? 'Cancel' : 'Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.isEn ? 'Delete' : 'Удалить'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(databaseProvider).deleteRoutingRule(r.id);
      await _loadRouting();
    }
  }

  Future<void> _addRuleDialog() async {
    final profile = _selectedProfile;
    if (profile == null || profile.isLocked || !_editUnlocked) return;

    final s = AppStrings.of(context);
    String ruleType = 'domain_suffix';
    String action = 'direct';
    final ctrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(s.isEn ? 'New Routing Rule' : 'Новое правило маршрутизации'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Builder(
                builder: (fieldCtx) {
                  final typeOptions = [
                    ('domain_suffix', s.isEn ? 'Domain (suffix)' : 'Домен (суффикс)'),
                    ('domain', s.isEn ? 'Exact domain' : 'Точный домен'),
                    ('domain_keyword', s.isEn ? 'Keyword' : 'Ключевое слово'),
                    ('ip_cidr', 'IP / CIDR'),
                    ('geosite', 'GeoSite (category-ru)'),
                    ('geoip', 'GeoIP (ru)'),
                  ];
                  final curLabel = typeOptions
                      .firstWhere((e) => e.$1 == ruleType, orElse: () => typeOptions.first)
                      .$2;
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    focusColor: Colors.transparent,
                    onTap: () async {
                      final picked = await showFrierenMenu<String>(
                        context: fieldCtx,
                        minWidth: 210,
                        items: [
                          for (final opt in typeOptions)
                            FrierenMenuItem<String>(
                              value: opt.$1,
                              label: opt.$2,
                              selected: opt.$1 == ruleType,
                            ),
                        ],
                      );
                      if (picked != null) setDlg(() => ruleType = picked);
                    },
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: s.isEn ? 'Type' : 'Тип',
                        suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                      ),
                      child: Text(curLabel, style: const TextStyle(fontSize: 13.5)),
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                decoration: InputDecoration(
                  labelText: s.isEn ? 'Value' : 'Значение',
                  hintText: 'vk.com, category-ru, 192.168.0.0/16',
                ),
              ),
              const SizedBox(height: 10),
              Builder(
                builder: (fieldCtx) {
                  final actionOptions = [
                    ('direct', 'Direct'),
                    ('proxy', 'Proxy (VPN)'),
                    ('block', s.isEn ? 'Block' : 'Блокировать'),
                  ];
                  final curLabel = actionOptions
                      .firstWhere((e) => e.$1 == action, orElse: () => actionOptions.first)
                      .$2;
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    focusColor: Colors.transparent,
                    onTap: () async {
                      final picked = await showFrierenMenu<String>(
                        context: fieldCtx,
                        minWidth: 180,
                        items: [
                          for (final opt in actionOptions)
                            FrierenMenuItem<String>(
                              value: opt.$1,
                              label: opt.$2,
                              selected: opt.$1 == action,
                            ),
                        ],
                      );
                      if (picked != null) setDlg(() => action = picked);
                    },
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: s.isEn ? 'Action' : 'Действие',
                        suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                      ),
                      child: Text(curLabel, style: const TextStyle(fontSize: 13.5)),
                    ),
                  );
                },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.cancel)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.add)),
          ],
        ),
      ),
    );

    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await ref
          .read(databaseProvider)
          .addRoutingRule(profile.id, ruleType, ctrl.text, action);
      await _loadRouting();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final s = AppStrings.of(context);
    final isLockedBySub = _selectedProfile?.isLocked ?? false;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: tokens.cardBorder)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: MotionSegmentedBar(
                labels: [
                  s.isEn ? 'Network Rules' : 'Правила сети',
                  s.isEn ? 'Apps (Per-App)' : 'Приложения (Per-App)',
                ],
                icons: const [
                  Icons.alt_route_rounded,
                  Icons.apps_rounded,
                ],
                selectedIndex: _tabs.index,
                onChanged: (idx) {
                  _tabs.animateTo(idx);
                  setState(() {});
                },
              ),
            ),
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              // Tab 1: Routing Profiles & Protected Rules
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Warning banner for advanced users
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: tokens.staffGold.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: tokens.staffGold.withValues(alpha: 0.45)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            color: tokens.staffGold, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.routingWarningTitle,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: tokens.staffGold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                s.routingWarningBody,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  Text(
                    s.isEn ? 'Routing Profiles' : 'Профили маршрутизации',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  const SizedBox(height: 8),
                  for (final p in _profiles)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: RadioListTile<int>(
                        value: p.id,
                        groupValue: _selectedProfile?.id,
                        title: Row(
                          children: [
                            Expanded(child: Text(p.name)),
                            if (p.isLocked)
                              Icon(Icons.lock_outline_rounded,
                                  size: 16, color: tokens.staffGold),
                          ],
                        ),
                        subtitle: Text(
                          '${p.globalProxy ? (s.isEn ? "Default: Proxy" : "По умолчанию: Proxy") : (s.isEn ? "Default: Direct" : "По умолчанию: Direct")} • ${p.remoteDnsType}',
                        ),
                        onChanged: (id) async {
                          if (id == null) return;
                          await ref.read(databaseProvider).setActiveRoutingProfile(
                                id,
                                subscriptionId: p.subscriptionId,
                              );
                          await _loadRouting();
                        },
                      ),
                    ),
                  const SizedBox(height: 8),
                  Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Consumer(
                      builder: (_, r, __) {
                        final geo = r.watch(coreVersionProvider).valueOrNull?.geoStatus;
                        final ready = geo?.isReady ?? false;
                        final sizeMb = geo != null
                            ? ((geo.geositeSize + geo.geoipSize) / (1024 * 1024))
                                .toStringAsFixed(1)
                            : null;
                        final hasCustom = (_selectedProfile?.geositeUrl.isNotEmpty ?? false) ||
                            (_selectedProfile?.geoipUrl.isNotEmpty ?? false);
                        return LayoutBuilder(
                          builder: (_, box) {
                            final compact = box.maxWidth < 520;
                            final infoRow = Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(
                                    Icons.public_rounded,
                                    color: ready ? tokens.shieldTeal : tokens.staffGold,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        s.geoAssetsStatus,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        ready
                                            ? '${s.geoAssetsReady}${sizeMb != null ? ' • $sizeMb MB' : ''}${hasCustom ? ' • ${_selectedProfile!.name}' : ''}'
                                            : s.geoAssetsMissing,
                                        style: TextStyle(fontSize: 12, color: tokens.mutedText),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!compact) ...[
                                  const SizedBox(width: 12),
                                  OutlinedButton.icon(
                                    onPressed: () => ref.read(vpnControllerProvider).updateGeoFiles(
                                          geositeUrl: _selectedProfile?.geositeUrl,
                                          geoipUrl: _selectedProfile?.geoipUrl,
                                        ),
                                    icon: const Icon(Icons.download_rounded, size: 16),
                                    label: Text(s.updateGeo),
                                  ),
                                ],
                              ],
                            );
                            if (!compact) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                                child: infoRow,
                              );
                            }
                            return Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  infoRow,
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    onPressed: () => ref.read(vpnControllerProvider).updateGeoFiles(
                                          geositeUrl: _selectedProfile?.geositeUrl,
                                          geoipUrl: _selectedProfile?.geoipUrl,
                                        ),
                                    icon: const Icon(Icons.download_rounded, size: 16),
                                    label: Text(s.updateGeo),
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Text(
                        s.isEn ? 'Active Profile Rules' : 'Правила активного профиля',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      if (!isLockedBySub)
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _toggleEditUnlock,
                              icon: Icon(
                                _editUnlocked
                                    ? Icons.lock_open_rounded
                                    : Icons.lock_outline_rounded,
                                size: 16,
                              ),
                              label: Text(
                                  _editUnlocked ? s.lockEditing : s.unlockEditing),
                            ),
                            if (_editUnlocked)
                              FilledButton.icon(
                                onPressed: _addRuleDialog,
                                icon: const Icon(Icons.add_rounded, size: 17),
                                label: Text(s.add),
                              ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_rules.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          s.isEn
                              ? 'No custom rules — traffic follows profile default policy.'
                              : 'Нет правил — весь трафик идёт по политике профиля.',
                        ),
                      ),
                    )
                  else
                    for (final r in _rules)
                      Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          dense: true,
                          leading: _ActionBadge(action: r.action, tokens: tokens),
                          title: Text(r.value,
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(r.ruleType),
                          trailing: (!isLockedBySub && _editUnlocked)
                              ? IconButton(
                                  tooltip: s.isEn ? 'Delete rule' : 'Удалить правило',
                                  icon: Icon(Icons.delete_outline_rounded,
                                      size: 18, color: tokens.mimicCrimson),
                                  onPressed: () => _confirmDeleteRule(r),
                                )
                              : Icon(Icons.shield_outlined,
                                  size: 16, color: tokens.mutedText),
                        ),
                      ),
                  const SizedBox(height: 8),
                  Text(
                    s.isEn
                        ? 'Rule changes take effect on the next reconnect.'
                        : 'Изменения правил применяются при следующем переподключении VPN.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),

              // Tab 2: Per-App Proxy
              Column(
                children: [
                  if (!Platform.isAndroid)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: tokens.subtleSurface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: tokens.cardBorder),
                        ),
                        child: Text(
                          s.isEn
                              ? 'Per-App Proxy filtering is currently supported on Android only.'
                              : 'Фильтрация трафика по приложениям пока работает только на Android.',
                          style: TextStyle(fontSize: 12, color: tokens.mutedText),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
                      children: [
                        SegmentedButton<String>(
                          segments: [
                            ButtonSegment(
                                value: 'off', label: Text(s.isEn ? 'Off' : 'Выкл')),
                            ButtonSegment(
                                value: 'bypass',
                                label: Text(s.isEn ? 'Bypass' : 'Обходить')),
                            ButtonSegment(
                                value: 'allow',
                                label: Text(s.isEn ? 'Only these' : 'Только эти')),
                          ],
                          selected: {Platform.isAndroid ? (settings?.perAppMode ?? 'off') : 'off'},
                          onSelectionChanged: !Platform.isAndroid
                              ? null
                              : (sel) async {
                                  await ref
                                      .read(settingsProvider.notifier)
                                      .update({'per_app_mode': sel.first});
                                  await _loadApps();
                                },
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          onChanged: (v) =>
                              setState(() => _appSearch = v.trim().toLowerCase()),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search_rounded),
                            hintText: Platform.isWindows
                                ? (s.isEn ? 'Search process (.exe)...' : 'Поиск процесса (.exe)...')
                                : (Platform.isLinux || Platform.isMacOS)
                                    ? (s.isEn ? 'Search process...' : 'Поиск процесса...')
                                    : (s.isEn ? 'Search app...' : 'Поиск приложения...'),
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_loadingApps) const LinearProgressIndicator(minHeight: 2),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: [
                        for (final app in _installedApps.where((a) =>
                            _appSearch.isEmpty ||
                            a.name.toLowerCase().contains(_appSearch) ||
                            a.identifier.toLowerCase().contains(_appSearch)))
                          CheckboxListTile(
                            dense: true,
                            value: _selectedAppIds.contains(app.identifier),
                            title: Text(app.name),
                            subtitle: Text(app.identifier,
                                style: const TextStyle(fontSize: 11)),
                            onChanged: (!Platform.isAndroid || (settings?.perAppMode ?? 'off') == 'off')
                                ? null
                                : (checked) async {
                                    final mode = settings!.perAppMode;
                                    final platform = currentPlatformKey();
                                    await ref.read(databaseProvider).togglePerAppRule(
                                          platform: platform,
                                          mode: mode,
                                          identifier: app.identifier,
                                          appName: app.name,
                                          enabled: checked ?? false,
                                        );
                                    setState(() {
                                      if (checked == true) {
                                        _selectedAppIds.add(app.identifier);
                                      } else {
                                        _selectedAppIds.remove(app.identifier);
                                      }
                                    });
                                  },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ActionBadge extends StatelessWidget {
  final String action;
  final FrierenThemeTokens tokens;
  const _ActionBadge({required this.action, required this.tokens});

  @override
  Widget build(BuildContext context) {
    final color = action == 'proxy'
        ? tokens.manaViolet
        : action == 'direct'
            ? tokens.shieldTeal
            : tokens.mimicCrimson;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        action.toUpperCase(),
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: color),
      ),
    );
  }
}
