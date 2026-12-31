import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/motion_primitives.dart';
import '../../core_bridge/dto/models.dart';
import '../about/about_screen.dart';
import '../about/app_update_service.dart';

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
        Future<void> patch(
          Map<String, Object?> values, {
          bool requiresReconnect = false,
        }) async {
          try {
            await ref.read(settingsProvider.notifier).update(values);
            if (requiresReconnect && context.mounted) {
              final st = ref.read(vpnStatusProvider).valueOrNull?.state;
              if (st == VpnConnectionState.connected ||
                  st == VpnConnectionState.connecting) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    duration: const Duration(seconds: 2),
                    content: Text(
                      sStr.isEn
                          ? 'Reconnect VPN to apply this setting'
                          : 'Переподключите VPN, чтобы применить настройку',
                    ),
                  ),
                );
              }
            }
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
                  onChanged: (v) =>
                      patch({'fragment_enabled': v ? 1 : 0}, requiresReconnect: true),
                ),
                SwitchListTile(
                  dense: true,
                  title: Text(sStr.enableMux),
                  subtitle: Text(
                    sStr.isEn
                        ? 'Disabled automatically for Vision, UDP & XHTTP'
                        : 'Отключается для Vision, UDP и XHTTP',
                    style: TextStyle(fontSize: 11, color: tokens.mutedText),
                  ),
                  value: s.muxEnabled,
                  onChanged: (v) =>
                      patch({'mux_enabled': v ? 1 : 0}, requiresReconnect: true),
                ),
                _DropdownRow<String>(
                  title: sStr.preferredIpType,
                  value: (s.ipv6Mode == 'disable' || s.ipv6Mode == 'enable')
                      ? s.ipv6Mode
                      : 'prefer_v4',
                  items: [
                    DropdownMenuItem(
                        value: 'prefer_v4',
                        child: Text(sStr.isEn ? 'IPv4 → IPv6' : 'IPv4 → IPv6 (авто)')),
                    DropdownMenuItem(
                        value: 'disable',
                        child: Text(sStr.isEn ? 'IPv4 Only' : 'Только IPv4')),
                    const DropdownMenuItem(value: 'enable', child: Text('IPv4 + IPv6')),
                  ],
                  onChanged: (v) => patch({'ipv6_mode': v}, requiresReconnect: true),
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
                  onTap: () => _editPortsDialog(
                    context,
                    s,
                    (m) => patch(m, requiresReconnect: true),
                    sStr,
                  ),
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
                  value: const ['proxy_get', 'proxy_head', 'tcp']
                          .contains(s.pingType)
                      ? s.pingType
                      : 'proxy_get',
                  items: const [
                    DropdownMenuItem(value: 'proxy_get', child: Text('Via Proxy (GET)')),
                    DropdownMenuItem(value: 'proxy_head', child: Text('Via Proxy (HEAD)')),
                    DropdownMenuItem(value: 'tcp', child: Text('TCP')),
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
                  subtitle: Text(
                    sStr.isEn ? 'TUN mode only' : 'Только режим TUN',
                    style: TextStyle(fontSize: 11, color: tokens.mutedText),
                  ),
                  value: s.fakeDnsEnabled,
                  onChanged: (v) =>
                      patch({'fake_dns_enabled': v ? 1 : 0}, requiresReconnect: true),
                ),
                SwitchListTile(
                  dense: true,
                  title: Text(sStr.sniffingLabel),
                  value: s.sniffingEnabled,
                  onChanged: (v) =>
                      patch({'sniffing_enabled': v ? 1 : 0}, requiresReconnect: true),
                ),
                SwitchListTile(
                  dense: true,
                  title: const Text('Allow Insecure'),
                  value: s.allowInsecure,
                  onChanged: (v) =>
                      patch({'allow_insecure': v ? 1 : 0}, requiresReconnect: true),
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
                  subtitle: Text(
                    s.lanSharing
                        ? (sStr.isEn
                            ? '0.0.0.0:${s.socksPort} / :${s.httpPort}'
                            : '0.0.0.0:${s.socksPort} / :${s.httpPort}')
                        : (sStr.isEn ? 'Localhost only' : 'Только локальный ПК'),
                    style: TextStyle(fontSize: 11, color: tokens.mutedText),
                  ),
                  value: s.lanSharing,
                  onChanged: (v) =>
                      patch({'lan_sharing': v ? 1 : 0}, requiresReconnect: true),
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
                  leading: Icon(
                    Icons.restart_alt_rounded,
                    size: 18,
                    color: tokens.mimicCrimson,
                  ),
                  title: Text(
                    sStr.isEn
                        ? 'Reset settings to defaults'
                        : 'Сбросить настройки по умолчанию',
                    style: TextStyle(
                      color: tokens.mimicCrimson,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    sStr.isEn
                        ? 'Restores tunnel, DNS, ping & ports (keeps subscriptions)'
                        : 'Сбросит туннель, порты, пинг и флаги (подписки сохранятся)',
                    style: TextStyle(fontSize: 11, color: tokens.mutedText),
                  ),
                  onTap: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text(
                          sStr.isEn
                              ? 'Reset to defaults?'
                              : 'Сбросить настройки?',
                        ),
                        content: Text(
                          sStr.isEn
                              ? 'All tunnel, fragmentation, multiplexer, port, IPv6 and ping settings will return to default values. Your subscriptions and servers will NOT be deleted.'
                              : 'Все параметры туннеля, режима подключения, фрагментации, мультиплексора, портов, IPv6 и пинга вернутся к стандартным. Ваши подписки и серверы останутся на месте.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(false),
                            child: Text(sStr.cancel),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: tokens.mimicCrimson,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => Navigator.of(ctx).pop(true),
                            child: Text(
                              sStr.isEn ? 'Reset' : 'Сбросить',
                            ),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true) return;
                    await patch({
                      'tunnel_mode': 'tun',
                      'per_app_mode': 'off',
                      'fragment_enabled': 0,
                      'fragment_packets': 'tlshello',
                      'fragment_length': '10-20',
                      'fragment_interval': '10-20',
                      'mux_enabled': 0,
                      'mux_concurrency': 8,
                      'fake_dns_enabled': 0,
                      'sniffing_enabled': 1,
                      'allow_insecure': 0,
                      'ipv6_mode': 'prefer_v4',
                      'lan_sharing': 0,
                      'socks_port': 10808,
                      'http_port': 10809,
                      'ping_type': 'proxy_get',
                      'ping_display': 'ms',
                      'ping_test_url': 'https://cp.cloudflare.com/generate_204',
                      'ping_on_launch': 0,
                      'auto_select_fastest': 0,
                      'auto_connect_on_boot': 0,
                      'send_hwid_default': 1,
                      'intercept_happ_links': 1,
                    }, requiresReconnect: true);
                    ref.read(processBannerProvider.notifier).complete(
                          sStr.isEn
                              ? 'All settings reset to defaults'
                              : 'Настройки сброшены по умолчанию',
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
                  leading: Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: tokens.mutedText,
                  ),
                  title: Text(sStr.aboutApp),
                  subtitle: Text(
                    'FrierenVPN App ${FrierenAppMeta.appVersionDisplay}',
                    style: TextStyle(fontSize: 11, color: tokens.mutedText),
                  ),
                  trailing: Consumer(
                    builder: (_, r, __) {
                      final hasUpdate = r.watch(
                        appUpdateProvider.select((u) => u.hasUpdate),
                      );
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (hasUpdate)
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 8),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: tokens.staffGold,
                              ),
                            ),
                          const Icon(Icons.chevron_right_rounded, size: 18),
                        ],
                      );
                    },
                  ),
                  onTap: () => AboutScreen.open(context),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _editPortsDialog(
    BuildContext context,
    AppSettingsModel s,
    Future<void> Function(Map<String, Object?>) patch,
    AppStrings sStr,
  ) async {
    final socksCtrl = TextEditingController(text: s.socksPort.toString());
    final httpCtrl = TextEditingController(text: s.httpPort.toString());
    try {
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
        final sp = int.tryParse(socksCtrl.text.trim());
        final hp = int.tryParse(httpCtrl.text.trim());
        if (sp == null || hp == null || sp < 1 || sp > 65535 || hp < 1 || hp > 65535 || sp == hp) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  sStr.isEn
                      ? 'Enter distinct valid ports (1–65535)'
                      : 'Укажите разные корректные порты (1–65535)',
                ),
              ),
            );
          }
          return;
        }
        await patch({'socks_port': sp, 'http_port': hp});
      }
    } finally {
      socksCtrl.dispose();
      httpCtrl.dispose();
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
