import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_theme.dart';
import '../../app/widgets/motion_primitives.dart';
import '../about/app_update_service.dart';

class PromoItem {
  final String id;
  final String placement; // empty_state | subs_banner | home_footer
  final String badge;
  final String title;
  final String subtitle;
  final String ctaText;
  final String actionUrl;

  const PromoItem({
    required this.id,
    required this.placement,
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.ctaText,
    required this.actionUrl,
  });

  factory PromoItem.fromJson(Map<String, dynamic> j) => PromoItem(
        id: j['id'] as String? ?? 'frieren_promo',
        placement: j['placement'] as String? ?? 'empty_state',
        badge: j['badge'] as String? ?? 'FrierenVPN',
        title: j['title'] as String? ?? 'FrierenVPN',
        subtitle: j['subtitle'] as String? ?? '',
        ctaText: j['cta_text'] as String? ?? 'Открыть',
        actionUrl: j['action_url'] as String? ?? 'https://t.me/FrierenVPN_bot',
      );
}

/// Remote Config endpoint for future FrierenVPN promo cards.
/// Stays disabled (returns empty list) until endpoint is configured.
final promoItemsProvider = FutureProvider<List<PromoItem>>((ref) async {
  final subs = await ref.watch(subscriptionsProvider.future);
  if (subs.any((s) => s.isFrierenNative)) {
    return const [];
  }

  const endpoint = ''; // Configure Remote Config URL when ready to show promos
  if (endpoint.isEmpty) {
    return const [];
  }

  try {
    final os = currentPlatformKey();
    final resp = await http
        .get(Uri.parse('$endpoint?platform=$os'))
        .timeout(const Duration(seconds: 4));
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return (data['items'] as List<dynamic>? ?? [])
          .where((e) => e['is_active'] == true)
          .map((e) => PromoItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
  } catch (_) {}

  return const [];
});

class FrierenPromoBanner extends ConsumerWidget {
  final String placement;
  const FrierenPromoBanner({super.key, required this.placement});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final promoAsync = ref.watch(promoItemsProvider);
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;

    return promoAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
      data: (items) {
        final item = items.where((e) => e.placement == placement).firstOrNull;
        if (item == null) return const SizedBox.shrink();

        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: tokens.subtleSurface,
            border: Border.all(color: tokens.cardBorder),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/icons/app_icon.jpg',
                  width: 38,
                  height: 38,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    if (item.subtitle.isNotEmpty)
                      Text(
                        item.subtitle,
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () async {
                  final uri = Uri.tryParse(item.actionUrl);
                  if (uri != null) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                child: Text(item.ctaText),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Built-in promotional card displayed when the user has no subscriptions added yet.
class NoSubscriptionPromoCard extends ConsumerWidget {
  final bool compact;
  const NoSubscriptionPromoCard({super.key, this.compact = false});

  static const String telegramBotUrl = FrierenAppMeta.telegramBotUrl;
  static const String websiteUrl = FrierenAppMeta.mainSiteUrl;

  void _openWebsite(WidgetRef ref, AppStrings sStr) {
    launchUrl(Uri.parse(websiteUrl), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);

    if (compact) {
      final narrow = MediaQuery.of(context).size.width < 430;
      final siteBtn = MotionPressScale(
        pressedScale: 0.94,
        onTap: () => _openWebsite(ref, sStr),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: tokens.manaViolet,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.public_rounded,
                size: 14,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
              const SizedBox(width: 5),
              Text(
                sStr.isEn ? 'Site' : 'Сайт',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
              ),
            ],
          ),
        ),
      );
      final botBtn = MotionPressScale(
        pressedScale: 0.94,
        onTap: () => launchUrl(
          Uri.parse(telegramBotUrl),
          mode: LaunchMode.externalApplication,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: tokens.manaViolet,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.telegram,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
              const SizedBox(width: 5),
              Text(
                sStr.isEn ? 'Get VPN' : 'Оформить',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
              ),
            ],
          ),
        ),
      );

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: tokens.staffGold.withValues(alpha: 0.45)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset(
                    'assets/icons/app_icon.jpg',
                    width: 34,
                    height: 34,
                    cacheWidth: 72,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        sStr.isEn ? 'No subscription yet?' : 'Нет активной подписки?',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                        ),
                      ),
                      Text(
                        sStr.isEn ? 'Get yours via bot or site' : 'Оформите доступ у нас!',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: tokens.mutedText,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!narrow) ...[
                  const SizedBox(width: 6),
                  siteBtn,
                  const SizedBox(width: 6),
                  botBtn,
                ],
              ],
            ),
            if (narrow) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: botBtn),
                  const SizedBox(width: 8),
                  Expanded(child: siteBtn),
                ],
              ),
            ],
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.staffGold.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/icons/app_icon.jpg',
                  width: 38,
                  height: 38,
                  cacheWidth: 80,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sStr.isEn
                          ? 'No active subscription?\nGet one with us!'
                          : 'Нет активной подписки?\nМожете оформить её у нас!',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      sStr.isEn
                          ? 'Fast servers, white-list bypass, Windows & Android.'
                          : 'Быстрые серверы, обход белых списков, Windows и Android.',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.3,
                        color: tokens.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  ),
                  onPressed: () => launchUrl(
                    Uri.parse(telegramBotUrl),
                    mode: LaunchMode.externalApplication,
                  ),
                  icon: const Icon(Icons.telegram, size: 16),
                  label: const Text(
                    '@FrierenVPN_bot',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  ),
                  onPressed: () => _openWebsite(ref, sStr),
                  icon: const Icon(Icons.public_rounded, size: 15),
                  label: const Text(
                    'site.frieren.lol',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
