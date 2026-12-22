import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// Central build & portal metadata for FrierenVPN.
abstract final class FrierenAppMeta {
  static const String appVersion = String.fromEnvironment(
    'FRIEREN_APP_VERSION',
    defaultValue: '1.0.40',
  );
  static const int appBuild = int.fromEnvironment(
    'FRIEREN_APP_BUILD',
    defaultValue: 202,
  );
  static const String appVersionDisplay = '$appVersion ($appBuild)';

  static const String telegramSupportUrl = 'https://t.me/FrierenVPN_Support_bot';
  static const String telegramBotUrl = 'https://t.me/FrierenVPN_bot';
  static const String websiteUrl = 'https://download.frieren.lol';
  static const String mainSiteUrl = 'https://site.frieren.lol';

  /// Origin + bootstrap mirrors for updates & dynamic mirror list discovery.
  static const List<String> bootstrapMirrors = <String>[
    'https://updates.frieren.lol',
  ];
}

enum AppUpdateStatus {
  upToDate,
  available,
  checking,
  error,
}

class MirrorEndpoint {
  final String url;
  final int priority;
  final int weight;
  final String region;

  const MirrorEndpoint({
    required this.url,
    this.priority = 1,
    this.weight = 100,
    this.region = 'global',
  });

  factory MirrorEndpoint.fromJson(Map<String, dynamic> j) => MirrorEndpoint(
        url: (j['url'] as String? ?? '').trim(),
        priority: (j['priority'] as num?)?.toInt() ?? 100,
        weight: (j['weight'] as num?)?.toInt() ?? 100,
        region: j['region'] as String? ?? 'global',
      );
}

class AppReleaseInfo {
  final String version;
  final int build;
  final String releasedAt;
  final bool critical;
  final String changelogRu;
  final String changelogEn;
  final String downloadPath;
  final String sha256;
  final String googlePlayUrl;

  const AppReleaseInfo({
    required this.version,
    this.build = 0,
    this.releasedAt = '',
    this.critical = false,
    this.changelogRu = '',
    this.changelogEn = '',
    this.downloadPath = '',
    this.sha256 = '',
    this.googlePlayUrl = '',
  });
}

class AppUpdateState {
  final AppUpdateStatus status;
  final AppReleaseInfo? latestRelease;
  final String activeMirrorUrl;
  final List<MirrorEndpoint> mirrors;
  final DateTime? lastCheckedAt;
  final String? errorMessage;
  final bool mirrorsConfigured;

  const AppUpdateState({
    this.status = AppUpdateStatus.upToDate,
    this.latestRelease,
    this.activeMirrorUrl = '',
    this.mirrors = const [],
    this.lastCheckedAt,
    this.errorMessage,
    this.mirrorsConfigured = false,
  });

  bool get hasUpdate => status == AppUpdateStatus.available;

  AppUpdateState copyWith({
    AppUpdateStatus? status,
    AppReleaseInfo? latestRelease,
    String? activeMirrorUrl,
    List<MirrorEndpoint>? mirrors,
    DateTime? lastCheckedAt,
    String? errorMessage,
    bool? mirrorsConfigured,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      latestRelease: latestRelease ?? this.latestRelease,
      activeMirrorUrl: activeMirrorUrl ?? this.activeMirrorUrl,
      mirrors: mirrors ?? this.mirrors,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      errorMessage: errorMessage,
      mirrorsConfigured: mirrorsConfigured ?? this.mirrorsConfigured,
    );
  }
}

final appUpdateProvider =
    StateNotifierProvider<AppUpdateController, AppUpdateState>((ref) {
  return AppUpdateController();
});

class AppUpdateController extends StateNotifier<AppUpdateState> {
  final http.Client? _injectedClient;
  final List<String> _seedMirrors;

  AppUpdateController({
    http.Client? httpClient,
    List<String>? seedMirrors,
  })  : _injectedClient = httpClient,
        _seedMirrors = seedMirrors ?? FrierenAppMeta.bootstrapMirrors,
        super(
          AppUpdateState(
            mirrorsConfigured:
                (seedMirrors ?? FrierenAppMeta.bootstrapMirrors).isNotEmpty,
            mirrors: [
              for (int i = 0;
                  i < (seedMirrors ?? FrierenAppMeta.bootstrapMirrors).length;
                  i++)
                MirrorEndpoint(
                  url: (seedMirrors ?? FrierenAppMeta.bootstrapMirrors)[i],
                  priority: i + 1,
                ),
            ],
          ),
        );

  Future<void> checkForUpdates({String? platformOverride}) async {
    if (state.status == AppUpdateStatus.checking) return;
    state = state.copyWith(status: AppUpdateStatus.checking, errorMessage: null);

    final mirrorUrls = _candidateMirrorUrls();
    if (mirrorUrls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 280));
      if (!mounted) return;
      state = state.copyWith(
        status: AppUpdateStatus.upToDate,
        lastCheckedAt: DateTime.now(),
        mirrorsConfigured: false,
      );
      return;
    }

    final ownsClient = _injectedClient == null;
    final client = _injectedClient ?? http.Client();
    try {
      String? workingMirror;
      Map<String, dynamic>? manifestJson;

      for (final base in mirrorUrls) {
        final normalized =
            base.endsWith('/') ? base.substring(0, base.length - 1) : base;
        try {
          final resp = await client
              .get(Uri.parse('$normalized/updates/versions.json'))
              .timeout(const Duration(seconds: 4));
          if (resp.statusCode >= 200 && resp.statusCode < 300) {
            final parsed = jsonDecode(utf8.decode(resp.bodyBytes));
            if (parsed is Map<String, dynamic>) {
              workingMirror = normalized;
              manifestJson = parsed;
              break;
            }
          }
        } catch (_) {
          // Try next mirror silently.
        }
      }

      if (workingMirror == null || manifestJson == null) {
        if (!mounted) return;
        state = state.copyWith(
          status: AppUpdateStatus.error,
          lastCheckedAt: DateTime.now(),
          errorMessage: 'Mirrors unreachable',
          mirrorsConfigured: true,
        );
        return;
      }

      final updatedMirrors = await _tryFetchMirrors(client, workingMirror);
      final parsedRelease = parseLatestForPlatform(
        manifestJson,
        platformOverride ?? currentPlatformArtifactKey(),
      );

      if (!mounted) return;
      final hasNewerBuild = parsedRelease != null &&
          parsedRelease.version == FrierenAppMeta.appVersion &&
          parsedRelease.build > FrierenAppMeta.appBuild;
      if (parsedRelease != null &&
          (isVersionNewer(parsedRelease.version, FrierenAppMeta.appVersion) ||
              hasNewerBuild)) {
        state = state.copyWith(
          status: AppUpdateStatus.available,
          latestRelease: parsedRelease,
          activeMirrorUrl: workingMirror,
          mirrors: updatedMirrors ?? state.mirrors,
          lastCheckedAt: DateTime.now(),
          mirrorsConfigured: true,
        );
      } else {
        state = state.copyWith(
          status: AppUpdateStatus.upToDate,
          latestRelease: parsedRelease,
          activeMirrorUrl: workingMirror,
          mirrors: updatedMirrors ?? state.mirrors,
          lastCheckedAt: DateTime.now(),
          mirrorsConfigured: true,
        );
      }
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  List<String> _candidateMirrorUrls() {
    final sorted = [...state.mirrors]
      ..sort((a, b) => a.priority.compareTo(b.priority));
    final seen = <String>{};
    final out = <String>[];
    for (final m in sorted) {
      if (m.url.isNotEmpty && seen.add(m.url)) out.add(m.url);
    }
    for (final b in _seedMirrors) {
      if (b.isNotEmpty && seen.add(b)) out.add(b);
    }
    return out;
  }

  Future<List<MirrorEndpoint>?> _tryFetchMirrors(
      http.Client client, String baseUrl) async {
    try {
      final resp = await client
          .get(Uri.parse('$baseUrl/updates/mirrors.json'))
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final j = jsonDecode(utf8.decode(resp.bodyBytes));
      if (j is! Map<String, dynamic>) return null;
      final list = j['mirrors'];
      if (list is! List) return null;
      final parsed = list
          .whereType<Map<String, dynamic>>()
          .map(MirrorEndpoint.fromJson)
          .where((m) => m.url.isNotEmpty)
          .toList();
      return parsed.isEmpty ? null : parsed;
    } catch (_) {
      return null;
    }
  }

  static String currentPlatformArtifactKey() {
    if (Platform.isAndroid) return 'android';
    if (Platform.isLinux) return 'linux';
    if (Platform.isMacOS) return 'macos';
    return 'windows';
  }

  static String artifactFieldForPlatform(String platformKey) {
    switch (platformKey) {
      case 'android':
        return 'android_apk';
      case 'linux':
        return 'linux_tarball';
      case 'macos':
        return 'macos_dmg';
      default:
        return 'windows_installer';
    }
  }

  static AppReleaseInfo? parseLatestForPlatform(
    Map<String, dynamic> j,
    String platformKey,
  ) {
    final latestMap = j['latest'];
    final targetVer =
        latestMap is Map ? (latestMap[platformKey] as String? ?? '') : '';
    final releases = j['releases'];
    if (releases is! List || releases.isEmpty) return null;

    Map<String, dynamic>? match;
    for (final item in releases.whereType<Map<String, dynamic>>()) {
      if (targetVer.isEmpty || item['version'] == targetVer) {
        match = item;
        break;
      }
    }
    match ??= releases.whereType<Map<String, dynamic>>().firstOrNull;
    if (match == null) return null;

    final changelog = match['changelog'];
    final artifacts = match['artifacts'];
    final artifactKey = artifactFieldForPlatform(platformKey);
    final artifact = artifacts is Map
        ? artifacts[artifactKey] as Map<String, dynamic>?
        : null;

    return AppReleaseInfo(
      version: match['version'] as String? ?? '',
      build: (match['build'] as num?)?.toInt() ?? 0,
      releasedAt: match['released_at'] as String? ?? '',
      critical: match['critical'] == true,
      changelogRu:
          changelog is Map ? (changelog['ru'] as String? ?? '') : '',
      changelogEn:
          changelog is Map ? (changelog['en'] as String? ?? '') : '',
      downloadPath: artifact?['path'] as String? ?? '',
      sha256: artifact?['sha256'] as String? ?? '',
      googlePlayUrl: j['google_play_url'] as String? ?? '',
    );
  }

  static bool isVersionNewer(String candidate, String current) {
    List<int> parseCore(String v) => v
        .split('+')[0]
        .split('-')[0]
        .split('.')
        .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    String preRelease(String v) {
      final base = v.split('+')[0];
      final dash = base.indexOf('-');
      return dash == -1 ? '' : base.substring(dash + 1).toLowerCase();
    }

    final a = parseCore(candidate);
    final b = parseCore(current);
    final len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av > bv;
    }

    // Equal core numbers: stable (no suffix) > pre-release (e.g. 1.0.0 > 1.0.0-beta)
    final preA = preRelease(candidate);
    final preB = preRelease(current);
    if (preA == preB) return false;
    if (preA.isEmpty && preB.isNotEmpty) return true;
    if (preA.isNotEmpty && preB.isEmpty) return false;
    return preA.compareTo(preB) > 0;
  }
}

/// Formats a concise OS + architecture description for the About screen.
String formatDeviceSummary({String coreOsInfo = ''}) {
  final archRaw = coreOsInfo.trim().split(RegExp(r'\s+')).lastOrNull ?? '';
  final arch = switch (archRaw) {
    'amd64' => 'x86_64',
    'arm64' => 'arm64',
    '386' => 'x86',
    _ => archRaw,
  };

  final verRaw = Platform.operatingSystemVersion.trim();
  if (Platform.isWindows) {
    final winBuild =
        RegExp(r'(\d+\.\d+\.\d+)').firstMatch(verRaw)?.group(1) ?? '';
    final isWin11 =
        (int.tryParse(winBuild.split('.').lastOrNull ?? '') ?? 0) >= 22000;
    final osName = winBuild.isEmpty
        ? 'Windows'
        : '${isWin11 ? "Windows 11" : "Windows 10"} ($winBuild)';
    final host = Platform.localHostname;
    return [osName, if (host.isNotEmpty) host, if (arch.isNotEmpty) arch]
        .join(' • ');
  }

  if (Platform.isMacOS) {
    final macVer =
        RegExp(r'Version\s+([0-9.]+)').firstMatch(verRaw)?.group(1) ?? verRaw;
    final osName = macVer.isNotEmpty ? 'macOS $macVer' : 'macOS';
    final host = Platform.localHostname;
    return [osName, if (host.isNotEmpty) host, if (arch.isNotEmpty) arch]
        .join(' • ');
  }

  if (Platform.isLinux) {
    final cleanVer = verRaw.replaceAll(RegExp(r'\s+'), ' ');
    final osName = cleanVer.isNotEmpty ? 'Linux ($cleanVer)' : 'Linux';
    final host = Platform.localHostname;
    return [osName, if (host.isNotEmpty) host, if (arch.isNotEmpty) arch]
        .join(' • ');
  }

  if (Platform.isAndroid) {
    final cleanVer = verRaw.replaceAll(RegExp(r'\s+'), ' ');
    final osName = cleanVer.isNotEmpty ? 'Android ($cleanVer)' : 'Android';
    return [osName, if (arch.isNotEmpty) arch].join(' • ');
  }

  return [
    Platform.operatingSystem,
    if (verRaw.isNotEmpty) verRaw,
    if (arch.isNotEmpty) arch,
  ].join(' • ');
}
