import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_motion.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/cosmic_backdrop.dart';
import '../../app/widgets/motion_primitives.dart';
import '../../core_bridge/dto/models.dart';
import 'app_update_service.dart';

/// Monochrome About & Updates screen inspired by Happ's Info section.
class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: FrierenMotion.resolve(context, FrierenMotion.standard),
        reverseTransitionDuration:
            FrierenMotion.resolve(context, FrierenMotion.fast),
        pageBuilder: (_, __, ___) => const AboutScreen(),
        transitionsBuilder: (_, anim, __, child) {
          final curve = CurvedAnimation(
            parent: anim,
            curve: FrierenMotion.easeOutCrisp,
            reverseCurve: FrierenMotion.easeOutExit,
          );
          return FadeTransition(
            opacity: curve,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.03),
                end: Offset.zero,
              ).animate(curve),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);
    final core = ref.watch(coreVersionProvider).valueOrNull ??
        const CoreVersionDto();
    final settings = ref.watch(settingsProvider).valueOrNull;
    final updateState = ref.watch(appUpdateProvider);
    final status = ref.watch(vpnStatusProvider).valueOrNull ??
        const VpnStatusDto(state: VpnConnectionState.disconnected);

    final tunLabel = core.tunVersion.isNotEmpty
        ? core.tunVersion
        : (Platform.isWindows
            ? 'tun2socks v2.7.0; Wintun'
            : Platform.isLinux
                ? 'tun2socks v2.7.0; Linux TUN'
                : Platform.isMacOS
                    ? 'tun2socks v2.7.0; macOS utun'
                    : 'tun2socks v2.7.0; VpnService');
    final xrayLabel =
        core.xrayVersion.isNotEmpty ? core.xrayVersion : 'v1.260327.0';
    final hwid = settings?.hwid ?? '—';
    final deviceInfo = formatDeviceSummary(coreOsInfo: core.osInfo);

    void copyValue(String label, String value) {
      Clipboard.setData(ClipboardData(text: value));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$label: ${sStr.copiedValue.toLowerCase()}')),
      );
    }

    Future<void> openExternal(String url) async {
      final uri = Uri.tryParse(url);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF060606).withValues(alpha: 0.90),
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: const Icon(Icons.arrow_back_rounded, size: 20),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(sStr.aboutApp),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: tokens.cardBorder),
        ),
      ),
      body: CosmicManaStage(
        state: status.state,
        throughputBps: 0,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              children: [
                // 1. Happ-style monochrome specification table
                ChoreographedSlideIn(
                  order: 0,
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D0D0D).withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: tokens.cardBorder),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Column(
                        children: [
                          _InfoSpecRow(
                            label: sStr.appVersionLabel,
                            value: FrierenAppMeta.appVersionDisplay,
                            tokens: tokens,
                            onTap: () => copyValue(
                              sStr.appVersionLabel,
                              FrierenAppMeta.appVersionDisplay,
                            ),
                          ),
                          _RowDivider(tokens.cardBorder),
                          _InfoSpecRow(
                            label: sStr.xrayVersionLabel,
                            value: xrayLabel,
                            tokens: tokens,
                            trailingIcon: Icons.system_update_alt_rounded,
                            onTap: () => _checkXrayCore(context, ref, sStr),
                          ),
                          _RowDivider(tokens.cardBorder),
                          _InfoSpecRow(
                            label: sStr.tunVersionLabel,
                            value: tunLabel,
                            tokens: tokens,
                            onTap: () => copyValue(sStr.tunVersionLabel, tunLabel),
                          ),
                          _RowDivider(tokens.cardBorder),
                          _InfoSpecRow(
                            label: 'HWID',
                            value: hwid,
                            mono: true,
                            tokens: tokens,
                            trailingIcon: Icons.copy_rounded,
                            onTap: hwid == '—'
                                ? null
                                : () => copyValue('HWID', hwid),
                          ),
                          _RowDivider(tokens.cardBorder),
                          _InfoSpecRow(
                            label: sStr.deviceInfoLabel,
                            value: deviceInfo,
                            tokens: tokens,
                            onTap: () =>
                                copyValue(sStr.deviceInfoLabel, deviceInfo),
                          ),
                          _RowDivider(tokens.cardBorder),
                          _InfoCustomRow(
                            label: sStr.urlSchemes,
                            tokens: tokens,
                            valueWidget: Wrap(
                              spacing: 6,
                              children: [
                                for (final scheme
                                    in const ['frierenvpn://', 'happ://'])
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: tokens.subtleSurface,
                                      borderRadius: BorderRadius.circular(6),
                                      border:
                                          Border.all(color: tokens.cardBorder),
                                    ),
                                    child: Text(
                                      scheme,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          _RowDivider(tokens.cardBorder),
                          _InfoSpecRow(
                            label: sStr.telegramLabel,
                            value: '@FrierenVPN_Support_bot',
                            tokens: tokens,
                            leadingValueIcon: Icons.telegram,
                            isLink: true,
                            onTap: () =>
                                openExternal(FrierenAppMeta.telegramSupportUrl),
                          ),
                          _RowDivider(tokens.cardBorder),
                          _InfoSpecRow(
                            label: sStr.botLabel,
                            value: '@FrierenVPN_bot',
                            tokens: tokens,
                            leadingValueIcon: Icons.smart_toy_outlined,
                            isLink: true,
                            onTap: () =>
                                openExternal(FrierenAppMeta.telegramBotUrl),
                          ),
                          _RowDivider(tokens.cardBorder),
                          _InfoSpecRow(
                            label: sStr.websiteLabel,
                            value: FrierenAppMeta.websiteUrl.isNotEmpty
                                ? FrierenAppMeta.websiteUrl
                                : sStr.websiteSoon,
                            tokens: tokens,
                            isMutedValue: FrierenAppMeta.websiteUrl.isEmpty,
                            isLink: FrierenAppMeta.websiteUrl.isNotEmpty,
                            onTap: () {
                              if (FrierenAppMeta.websiteUrl.isEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(sStr.updateMirrorsPending),
                                  ),
                                );
                              } else {
                                openExternal(FrierenAppMeta.websiteUrl);
                              }
                            },
                          ),
                          _RowDivider(tokens.cardBorder),
                          _InfoSpecRow(
                            label: sStr.thirdPartyLicenses,
                            value: sStr.showWord,
                            tokens: tokens,
                            isLink: true,
                            onTap: () {
                              showLicensePage(
                                context: context,
                                applicationName: 'FrierenVPN App',
                                applicationVersion:
                                    FrierenAppMeta.appVersionDisplay,
                                applicationIcon: Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: Image.asset(
                                      'assets/icons/app_icon.jpg',
                                      width: 52,
                                      height: 52,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // 2. Hero Update Status Card (Happ-style centered card in monochrome luxury)
                ChoreographedSlideIn(
                  order: 1,
                  child: _UpdateStatusCard(
                    state: updateState,
                    tokens: tokens,
                    sStr: sStr,
                    onCheckUpdates: () =>
                        ref.read(appUpdateProvider.notifier).checkForUpdates(),
                    onCheckXray: () => _checkXrayCore(context, ref, sStr),
                    onOpenDownload: () {
                      final release = updateState.latestRelease;
                      final shaPart = (release != null &&
                              release.sha256.isNotEmpty &&
                              release.sha256 != 'pending-first-release-build')
                          ? '?v=${Uri.encodeComponent(release.sha256.substring(0, release.sha256.length.clamp(0, 12)))}'
                          : '';
                      final url = (release != null &&
                              updateState.activeMirrorUrl.isNotEmpty &&
                              release.downloadPath.isNotEmpty)
                          ? '${updateState.activeMirrorUrl}/updates/${release.downloadPath.replaceFirst(RegExp(r'^/+'), '')}$shaPart'
                          : FrierenAppMeta.websiteUrl;
                      if (url.isNotEmpty) {
                        openExternal(url);
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _checkXrayCore(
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
                child: Text(sStr.isEn ? 'Update' : 'Обновить'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(sStr.cancel),
            ),
          ],
        ),
      );
    } catch (_) {}
  }
}

class _RowDivider extends StatelessWidget {
  final Color color;
  const _RowDivider(this.color);

  @override
  Widget build(BuildContext context) => Divider(height: 1, color: color);
}

class _InfoSpecRow extends StatelessWidget {
  final String label;
  final String value;
  final FrierenThemeTokens tokens;
  final bool mono;
  final bool isLink;
  final bool isMutedValue;
  final IconData? leadingValueIcon;
  final IconData? trailingIcon;
  final VoidCallback? onTap;

  const _InfoSpecRow({
    required this.label,
    required this.value,
    required this.tokens,
    this.mono = false,
    this.isLink = false,
    this.isMutedValue = false,
    this.leadingValueIcon,
    this.trailingIcon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 600;
    final valueColor = isMutedValue
        ? tokens.mutedText
        : isLink
            ? tokens.staffGold
            : Colors.white;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        focusColor: Colors.transparent,
        hoverColor: Colors.white.withValues(alpha: 0.05),
        splashColor: Colors.white.withValues(alpha: 0.09),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              SizedBox(
                width: isWide ? 220 : 138,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: tokens.mutedText,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  mainAxisAlignment: isWide
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.end,
                  children: [
                    if (leadingValueIcon != null) ...[
                      Icon(leadingValueIcon, size: 15, color: valueColor),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: isWide ? TextAlign.start : TextAlign.end,
                        style: TextStyle(
                          fontFamily: mono ? 'monospace' : null,
                          fontSize: 13,
                          fontWeight:
                              isLink ? FontWeight.w600 : FontWeight.w500,
                          color: valueColor,
                        ),
                      ),
                    ),
                    if (trailingIcon != null) ...[
                      const SizedBox(width: 8),
                      Icon(trailingIcon, size: 14, color: tokens.mutedText),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoCustomRow extends StatelessWidget {
  final String label;
  final Widget valueWidget;
  final FrierenThemeTokens tokens;

  const _InfoCustomRow({
    required this.label,
    required this.valueWidget,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 600;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: isWide ? 220 : 138,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: tokens.mutedText,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: isWide ? Alignment.centerLeft : Alignment.centerRight,
              child: valueWidget,
            ),
          ),
        ],
      ),
    );
  }
}

class _UpdateStatusCard extends StatelessWidget {
  final AppUpdateState state;
  final FrierenThemeTokens tokens;
  final AppStrings sStr;
  final VoidCallback onCheckUpdates;
  final VoidCallback onCheckXray;
  final VoidCallback onOpenDownload;

  const _UpdateStatusCard({
    required this.state,
    required this.tokens,
    required this.sStr,
    required this.onCheckUpdates,
    required this.onCheckXray,
    required this.onOpenDownload,
  });

  @override
  Widget build(BuildContext context) {
    final isChecking = state.status == AppUpdateStatus.checking;
    final hasUpdate = state.status == AppUpdateStatus.available;
    final deviceIcon = Platform.isAndroid || Platform.isIOS
        ? Icons.smartphone_rounded
        : Icons.laptop_mac_rounded;

    final badgeColor = hasUpdate ? tokens.staffGold : tokens.livePulse;
    final titleText = isChecking
        ? sStr.checkingUpdates
        : hasUpdate
            ? sStr.updateAvailableTitle(state.latestRelease?.version ?? '')
            : sStr.upToDateTitle;

    final checkedTime = state.lastCheckedAt != null
        ? '${state.lastCheckedAt!.hour.toString().padLeft(2, '0')}:${state.lastCheckedAt!.minute.toString().padLeft(2, '0')}'
        : null;

    final subtitleParts = <String>[
      if (hasUpdate)
        (sStr.isEn
            ? state.latestRelease?.changelogEn ?? ''
            : state.latestRelease?.changelogRu ?? ''),
      if (!state.mirrorsConfigured && state.lastCheckedAt != null)
        sStr.updateMirrorsPending,
      if (checkedTime != null)
        '${sStr.isEn ? "Checked at" : "Проверено в"} $checkedTime',
    ].where((p) => p.isNotEmpty).toList();

    return SpotlightPerspectiveCard(
      borderRadius: BorderRadius.circular(16),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      borderColor: hasUpdate
          ? tokens.staffGold.withValues(alpha: 0.55)
          : tokens.cardBorder,
      child: Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(deviceIcon, size: 42, color: Colors.white),
              Positioned(
                right: -4,
                top: -4,
                child: Container(
                  width: 19,
                  height: 19,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isChecking ? const Color(0xFF141414) : badgeColor,
                    border: Border.all(
                      color: const Color(0xFF0D0D0D),
                      width: 2,
                    ),
                  ),
                  child: Center(
                    child: isChecking
                        ? const SizedBox(
                            width: 9,
                            height: 9,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.6,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            hasUpdate
                                ? Icons.arrow_upward_rounded
                                : Icons.check_rounded,
                            size: 11,
                            color: Colors.black,
                          ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            titleText,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
              color: Colors.white,
            ),
          ),
          if (subtitleParts.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              subtitleParts.join(' • '),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: tokens.mutedText,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton(
                onPressed: isChecking
                    ? null
                    : (hasUpdate ? onOpenDownload : onCheckUpdates),
                child: Text(
                  hasUpdate ? sStr.downloadUpdateBtn : sStr.checkUpdatesBtn,
                ),
              ),
              OutlinedButton.icon(
                onPressed: onCheckXray,
                icon: const Icon(Icons.memory_rounded, size: 15),
                label: Text(sStr.checkXrayUpdate),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
