import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n/app_strings.dart';
import '../../app/providers.dart';
import '../../app/theme/frieren_theme.dart';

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
    final os = Platform.isAndroid ? 'android' : 'windows';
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
  const NoSubscriptionPromoCard({super.key});

  static const String telegramBotUrl = 'https://t.me/FrierenVPN_Support_bot';
  static const String websiteUrl = ''; // TODO: вставить URL сайта FrierenVPN, когда будет готов

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = Theme.of(context).extension<FrierenThemeTokens>()!;
    final sStr = AppStrings.of(context);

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
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sStr.isEn
                          ? 'No active subscription? Get one with us!'
                          : 'Нет активной подписки? Можете оформить её у нас!',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sStr.isEn
                          ? 'Fast servers, white-list bypass, and stable connection across Windows & Android.'
                          : 'Быстрые серверы, обход белых списков и стабильное соединение без ограничений.',
                      style: TextStyle(fontSize: 11.5, color: tokens.mutedText),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => launchUrl(
                  Uri.parse(telegramBotUrl),
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Icons.telegram, size: 16),
                label: const Text('@FrierenVPN_Support_bot'),
              ),
              OutlinedButton.icon(
                onPressed: websiteUrl.isEmpty
                    ? () {
                        ref.read(processBannerProvider.notifier).complete(
                              sStr.isEn
                                  ? 'Website coming soon — please use @FrierenVPN_Support_bot for now'
                                  : 'Сайт скоро откроется — пока оформить подписку можно в @FrierenVPN_Support_bot',
                              autoHide: const Duration(seconds: 4),
                            );
                      }
                    : () => launchUrl(
                          Uri.parse(websiteUrl),
                          mode: LaunchMode.externalApplication,
                        ),
                icon: Icon(Icons.public_rounded, size: 16, color: tokens.mutedText),
                label: Text(
                  sStr.isEn ? 'Website (soon)' : 'Сайт (скоро)',
                  style: TextStyle(color: tokens.mutedText),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
