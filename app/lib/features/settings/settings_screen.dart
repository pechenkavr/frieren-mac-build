import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/motion_primitives.dart';
import '../../core_bridge/dto/models.dart';

class SettingsScreen extends ConsumerWidget {
  final VoidCallback? onOpenRouting;
  final VoidCallback? onOpenPerApp;
  final VoidCallback? onOpenLogs;

  const SettingsScreen({
    super.key,
    this.onOpenRouting,
    this.onOpenPerApp,
    this.onOpenLogs,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsAsync = ref.watch(settingsProvider);
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);

    return settingsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Ошибка настроек: $e')),
      data: (s) {
        Future<void> patch(Map<String, Object?> values) async {
          try {
            await ref.read(settingsProvider.notifier).update(values);
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Ошибка сохранения настройки: $e')),
              );
            }
          }
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            _GroupLabel(sStr.interfaceSettings, tokens),
            _GroupedCard(
              tokens: tokens,
              children: [
                _DropdownRow<String>(
                  title: sStr.language,
                  value: (s.locale == 'en') ? 'en' : 'ru',
                  items: const [
                    DropdownMenuItem(value: 'ru', child: Text('Русский')),
                    DropdownMenuItem(value: 'en', child: Text('English')),
                  ],
                  onChanged: (v) => patch({'locale': v}),
                ),
              ],
            ),

            const SizedBox(height: 16),
            _GroupLabel(sStr.tunnelSettings, tokens),
            _GroupedCard(
              tokens: tokens,
              children: [
                ListTile(
                  dense: true,
                  title: Text(sStr.routingRules),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: onOpenRouting,
                ),
                ListTile(
                  dense: true,
                  title: Text(sStr.perAppProxy),
                  subtitle: Text(
                    s.perAppMode == 'off'
                        ? (sStr.isEn ? 'Off' : 'Выкл.')
                        : s.perAppMode == 'bypass'
                            ? (sStr.isEn ? 'Bypass' : 'Исключения')
                            : (sStr.isEn ? 'Allow only' : 'Только выбранные'),
                    style: TextStyle(fontSize: 11, color: tokens.mutedText),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: onOpenPerApp ?? onOpenRouting,
                ),
                SwitchListTile(
                  dense: true,
                  title: Text(sStr.enableFragment),
                  subtitle: Text(
                    s.fragmentEnabled
                        ? '${s.fragmentPackets} • len ${s.fragmentLength} • int ${s.fragmentInterval}'
                        : (sStr.isEn ? 'Off' : 'Выкл.'),
                    style: TextStyle(fontSize: 11, color: tokens.mutedText),
                  ),
                  secondary: IconButton(
                    tooltip: sStr.isEn ? 'Edit Fragment' : 'Настроить Fragment',
                    icon: const Icon(Icons.tune_rounded, size: 17),
                    onPressed: () => _editFragmentDialog(context, s, patch, sStr),
                  ),
                  value: s.fragmentEnabled,
                  onChanged: (v) => patch({'fragment_enabled': v ? 1 : 0}),
                ),
                SwitchListTile(
                  dense: true,
                  title: Text(sStr.enableMux),
                  subtitle: Text(
                    sStr.isEn
                        ? 'Disabled automatically for XTLS Vision'
                        : 'Автоматически отключается для XTLS Vision',
                    style: TextStyle(fontSize: 11, color: tokens.mutedText),
                  ),
                  value: s.muxEnabled,
                  onChanged: (v) => patch({'mux_enabled': v ? 1 : 0}),
                ),
                _DropdownRow<String>(
                  title: sStr.preferredIpType,
                  value: (s.ipv6Mode == 'disable' || s.ipv6Mode == 'enable')
                      ? s.ipv6Mode
                      : 'prefer_v4',
                  items: [
                    const DropdownMenuItem(value: 'prefer_v4', child: Text('IPv4')),
                    DropdownMenuItem(
                        value: 'disable',
                        child: Text(sStr.isEn ? 'IPv4 Only' : 'Только IPv4')),
                    const DropdownMenuItem(value: 'enable', child: Text('IPv4 + IPv6')),
                  ],
                  onChanged: (v) => patch({'ipv6_mode': v}),
                ),
                ListTile(
                  dense: true,
                  title: const Text('Inbounds'),
                  trailing: Text(
                    'SOCKS: ${s.socksPort} • HTTP: ${s.httpPort}  ›',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: tokens.mutedText,
                    ),
                  ),
                  onTap: () => _editPortsDialog(context, s, patch, sStr),
                ),
              ],
            ),

            const SizedBox(height: 16),
            _GroupLabel(sStr.additionalSettings, tokens),
            _GroupedCard(
              tokens: tokens,
              children: [
                _DropdownRow<String>(
                  title: sStr.pingType,
                  value: const ['proxy_get', 'proxy_head', 'tcp', 'icmp']
                          .contains(s.pingType)
                      ? s.pingType
                      : 'proxy_get',
                  items: const [
                    DropdownMenuItem(value: 'proxy_get', child: Text('Via Proxy (GET)')),
                    DropdownMenuItem(value: 'proxy_head', child: Text('Via Proxy (HEAD)')),
                    DropdownMenuItem(value: 'tcp', child: Text('TCP')),
                    DropdownMenuItem(value: 'icmp', child: Text('ICMP')),
                  ],
                  onChanged: (v) => patch({'ping_type': v}),
                ),
                _DropdownRow<String>(
                  title: sStr.pingDisplay,
                  value: s.pingDisplay == 'icon' ? 'icon' : 'ms',
                  items: [
                    DropdownMenuItem(
                        value: 'ms',
                        child: Text(sStr.isEn ? 'Time (ms)' : 'Время (ms)')),
                    DropdownMenuItem(
                        value: 'icon',
                        child: Text(sStr.isEn ? 'Icon' : 'Иконка')),
                  ],
                  onChanged: (v) => patch({'ping_display': v}),
                ),
                SwitchListTile(
                  dense: true,
                  title: Text(sStr.pingOnLaunch),
                  value: s.pingOnLaunch,
                  onChanged: (v) => patch({'ping_on_launch': v ? 1 : 0}),
                ),
                SwitchListTile(
                  dense: true,
                  title: const Text('FakeDNS'),
                  value: s.fakeDnsEnabled,
                  onChanged: (v) => patch({'fake_dns_enabled': v ? 1 : 0}),
                ),
                SwitchListTile(
                  dense: true,
                  title: Text(sStr.sniffingLabel),
                  value: s.sniffingEnabled,
                  onChanged: (v) => patch({'sniffing_enabled': v ? 1 : 0}),
                ),
                SwitchListTile(
                  dense: true,
                  title: const Text('Allow Insecure'),
                  value: s.allowInsecure,
                  onChanged: (v) => patch({'allow_insecure': v ? 1 : 0}),
                ),
                SwitchListTile(
                  dense: true,
                  title: Text(sStr.sendHwid),
                  subtitle: Text(
                    s.hwid,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: tokens.mutedText,
                    ),
                  ),
                  value: s.sendHwidDefault,
                  onChanged: (v) => patch({'send_hwid_default': v ? 1 : 0}),
                ),
                ListTile(
                  dense: true,
                  title: Text(sStr.copyHwid),
                  trailing: const Icon(Icons.copy_rounded, size: 16),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: s.hwid));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text(sStr.isEn ? 'HWID copied' : 'HWID скопирован')),
                    );
                  },
                ),
                SwitchListTile(
                  dense: true,
                  title: Text(sStr.interceptHapp),
                  value: s.interceptHappLinks,
                  onChanged: (v) => patch({'intercept_happ_links': v ? 1 : 0}),
                ),
                SwitchListTile(
                  dense: true,
                  title: Text(sStr.allowLan),
                  value: s.lanSharing,
                  onChanged: (v) => patch({'lan_sharing': v ? 1 : 0}),
                ),
              ],
            ),

            const SizedBox(height: 16),
            _GroupLabel(sStr.otherSection, tokens),
            _GroupedCard(
              tokens: tokens,
              children: [
                ListTile(
                  dense: true,
                  title: Text(sStr.navLogs),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: onOpenLogs,
                ),
                ListTile(
                  dense: true,
                  title: Text(sStr.updateGeo),
                  subtitle: Consumer(
                    builder: (_, r, __) {
                      final info = r.watch(coreVersionProvider).valueOrNull;
                      if (info == null) return const SizedBox.shrink();
                      final geo = info.geoStatus;
                      final statusText = geo.isReady
                          ? '${sStr.geoAssetsReady} • ${((geo.geositeSize + geo.geoipSize) / (1024 * 1024)).toStringAsFixed(1)} MB'
                          : sStr.geoAssetsMissing;
                      return Text(
                        statusText,
                        style: TextStyle(fontSize: 11, color: tokens.mutedText),
                      );
                    },
                  ),
                  trailing: const Icon(Icons.download_rounded, size: 18),
                  onTap: () => ref.read(vpnControllerProvider).updateGeoFiles(),
                ),
                ListTile(
                  dense: true,
                  title: Text(sStr.checkXrayUpdate),
                  subtitle: Consumer(
                    builder: (_, r, __) {
                      final info = r.watch(coreVersionProvider).valueOrNull;
                      final ver = (info?.xrayVersion.isNotEmpty ?? false)
                          ? 'Xray-core v${info!.xrayVersion}'
                          : 'Xray-core';
                      return Text(
                        ver,
                        style: TextStyle(fontSize: 11, color: tokens.mutedText),
                      );
                    },
                  ),
                  trailing: const Icon(Icons.system_update_alt_rounded, size: 18),
                  onTap: () => _handleXrayUpdateCheck(context, ref, sStr),
                ),
                ListTile(
                  dense: true,
                  title: Text(sStr.resetSettings,
                      style: TextStyle(color: tokens.mimicCrimson)),
                  onTap: () async {
                    await patch({
                      'fragment_enabled': 0,
                      'mux_enabled': 0,
                      'allow_insecure': 0,
                      'lan_sharing': 0,
                      'socks_port': 10808,
                      'http_port': 10809,
                    });
                    ref.read(processBannerProvider.notifier).complete(
                          sStr.isEn
                              ? 'Tunnel settings reset'
                              : 'Настройки туннеля сброшены',
                        );
                  },
                ),
              ],
            ),

            const SizedBox(height: 16),
            _GroupLabel(sStr.aboutApp, tokens),
            _GroupedCard(
              tokens: tokens,
              children: [
                ListTile(
                  dense: true,
                  title: Text(sStr.urlSchemes),
                  subtitle: Text(
                    sStr.urlSchemesSubtitle,
                    style: TextStyle(fontSize: 11, color: tokens.mutedText),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final scheme in const ['frierenvpn://', 'happ://']) ...[
                        Container(
                          margin: const EdgeInsets.only(left: 4),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: tokens.subtleSurface,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: tokens.cardBorder),
                          ),
                          child: Text(
                            scheme,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10.5,
                              color: tokens.manaViolet,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  onTap: () {
                    ref.read(processBannerProvider.notifier).complete(
                          sStr.isEn
                              ? 'Supports frierenvpn:// and happ:// links for one-tap import'
                              : 'Поддерживаются ссылки frierenvpn:// и happ:// для импорта в один тап',
                          autoHide: const Duration(seconds: 4),
                        );
                  },
                ),
                ListTile(
                  dense: true,
                  title: Text(sStr.version),
                  trailing: Consumer(
                    builder: (_, r, __) {
                      final info = r.watch(coreVersionProvider).valueOrNull;
                      final xray = (info?.xrayVersion.isNotEmpty ?? false)
                          ? 'Xray ${info!.xrayVersion}'
                          : 'Xray + tun2socks';
                      return Text(
                        '${info?.version ?? '1.0.0'} ($xray)',
                        style: TextStyle(fontSize: 12, color: tokens.mutedText),
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _handleXrayUpdateCheck(
    BuildContext context,
    WidgetRef ref,
    AppStrings sStr,
  ) async {
    try {
      final res = await ref.read(vpnControllerProvider).checkXrayUpdate();
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(sStr.xrayCoreTitle),
          content: Text(
            res.updateAvailable
                ? (sStr.isEn
                    ? 'A newer Xray-core version is available: ${res.latestVersion} (current: ${res.currentVersion}).'
                    : 'Доступна новая версия Xray-core: ${res.latestVersion} (установлена: ${res.currentVersion}).')
                : (sStr.isEn
                    ? 'Xray-core is up to date (${res.currentVersion}).'
                    : 'Установлена актуальная версия Xray-core (${res.currentVersion}).'),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                launchUrl(Uri.parse(res.releaseUrl),
                    mode: LaunchMode.externalApplication);
              },
              child: Text(sStr.isEn ? 'Releases' : 'Релиз на GitHub'),
            ),
            if (res.updateAvailable && res.canAutoUpdate)
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  ref
                      .read(vpnControllerProvider)
                      .runXrayCoreUpdate(targetVersion: 'latest');
                },
                child: Text(sStr.isEn ? 'Update now' : 'Обновить сейчас'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(sStr.isEn ? 'Close' : 'Закрыть'),
            ),
          ],
        ),
      );
    } catch (_) {}
  }

  Future<void> _editPortsDialog(
    BuildContext context,
    AppSettingsModel s,
    Future<void> Function(Map<String, Object?>) patch,
    AppStrings sStr,
  ) async {
    final socksCtrl = TextEditingController(text: s.socksPort.toString());
    final httpCtrl = TextEditingController(text: s.httpPort.toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(sStr.isEn ? 'Local Ports (Inbounds)' : 'Локальные порты (Inbounds)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: socksCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'SOCKS5'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: httpCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'HTTP'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(sStr.isEn ? 'Cancel' : 'Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(sStr.isEn ? 'Save' : 'Сохранить')),
        ],
      ),
    );
    if (ok == true) {
      final sp = int.tryParse(socksCtrl.text.trim()) ?? s.socksPort;
      final hp = int.tryParse(httpCtrl.text.trim()) ?? s.httpPort;
      await patch({'socks_port': sp, 'http_port': hp});
    }
  }

  Future<void> _editFragmentDialog(
    BuildContext context,
    AppSettingsModel s,
    Future<void> Function(Map<String, Object?>) patch,
    AppStrings sStr,
  ) async {
    final pktCtrl = TextEditingController(text: s.fragmentPackets);
    final lenCtrl = TextEditingController(text: s.fragmentLength);
    final intCtrl = TextEditingController(text: s.fragmentInterval);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('TLS Fragment'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: pktCtrl,
              decoration: const InputDecoration(labelText: 'packets (tlshello / 1-3)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: lenCtrl,
              decoration: const InputDecoration(labelText: 'length (10-20)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: intCtrl,
              decoration: const InputDecoration(labelText: 'interval ms (10-20)'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(sStr.isEn ? 'Cancel' : 'Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(sStr.isEn ? 'Save' : 'Сохранить')),
        ],
      ),
    );
    if (ok == true) {
      await patch({
        'fragment_packets': pktCtrl.text.trim().isEmpty ? 'tlshello' : pktCtrl.text.trim(),
        'fragment_length': lenCtrl.text.trim().isEmpty ? '10-20' : lenCtrl.text.trim(),
        'fragment_interval': intCtrl.text.trim().isEmpty ? '10-20' : intCtrl.text.trim(),
      });
    }
  }
}

class _GroupLabel extends StatelessWidget {
  final String text;
  final FrierenThemeTokens tokens;
  const _GroupLabel(this.text, this.tokens);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: tokens.mutedText,
        ),
      ),
    );
  }
}

class _GroupedCard extends StatelessWidget {
  final FrierenThemeTokens tokens;
  final List<Widget> children;

  const _GroupedCard({required this.tokens, required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1) Divider(height: 1, color: tokens.cardBorder),
          ],
        ],
      ),
    );
  }
}

class _DropdownRow<T> extends StatelessWidget {
  final String title;
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T> onChanged;

  const _DropdownRow({
    required this.title,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  String _extractLabel(Widget child) {
    if (child is Text && child.data != null) return child.data!;
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final selectedItem =
        items.where((it) => it.value == value).firstOrNull ?? items.firstOrNull;

    return ListTile(
      dense: true,
      title: Text(title),
      trailing: Builder(
        builder: (btnCtx) => Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(11),
            focusColor: Colors.transparent,
            onTap: () async {
              final picked = await showFrierenMenu<T>(
                context: btnCtx,
                items: [
                  for (final item in items)
                    if (item.value != null)
                      FrierenMenuItem<T>(
                        value: item.value as T,
                        label: _extractLabel(item.child),
                        selected: item.value == value,
                      ),
                ],
              );
              if (picked != null) onChanged(picked);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: tokens.subtleSurface,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DefaultTextStyle.merge(
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                    child: selectedItem?.child ?? const SizedBox.shrink(),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 17,
                    color: tokens.mutedText,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
