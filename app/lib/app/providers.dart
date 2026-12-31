import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../core_bridge/dto/models.dart';
import '../core_bridge/vpn_backend.dart';
import '../data/db/app_database.dart';
import 'widgets/country_flag.dart';

final databaseProvider = Provider<AppDatabase>((ref) => AppDatabase());

String currentPlatformKey() {
  if (Platform.isAndroid) return 'android';
  if (Platform.isLinux) return 'linux';
  if (Platform.isMacOS) return 'macos';
  return 'windows';
}

String currentOsDisplayName() {
  if (Platform.isAndroid) return 'Android';
  if (Platform.isLinux) return 'Linux';
  if (Platform.isMacOS) return 'macOS';
  return 'Windows';
}

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

enum ProcessStage { idle, running, success, error }

class ProcessStatus {
  final ProcessStage stage;
  final String message;
  final double? progress; // 0.0 .. 1.0 or null when indeterminate
  final String? detail;
  final int seq;

  const ProcessStatus({
    this.stage = ProcessStage.idle,
    this.message = '',
    this.progress,
    this.detail,
    this.seq = 0,
  });
}

class ProcessBannerNotifier extends StateNotifier<ProcessStatus> {
  Timer? _hideTimer;

  ProcessBannerNotifier() : super(const ProcessStatus());

  void start(String message, {double? progress, String? detail}) {
    _hideTimer?.cancel();
    state = ProcessStatus(
      stage: ProcessStage.running,
      message: message,
      progress: progress,
      detail: detail,
      seq: state.seq + 1,
    );
  }

  void update(String message, {double? progress, String? detail}) {
    if (state.stage != ProcessStage.running) {
      start(message, progress: progress, detail: detail);
      return;
    }
    state = ProcessStatus(
      stage: ProcessStage.running,
      message: message,
      progress: progress,
      detail: detail,
      seq: state.seq,
    );
  }

  void complete(String message,
      {Duration autoHide = const Duration(seconds: 2)}) {
    _hideTimer?.cancel();
    final nextSeq = state.seq + 1;
    state = ProcessStatus(
      stage: ProcessStage.success,
      message: message,
      seq: nextSeq,
    );
    _hideTimer = Timer(autoHide, () {
      if (mounted && state.seq == nextSeq) {
        state = ProcessStatus(seq: nextSeq);
      }
    });
  }

  void fail(String message,
      {Duration autoHide = const Duration(seconds: 5)}) {
    _hideTimer?.cancel();
    final nextSeq = state.seq + 1;
    state = ProcessStatus(
      stage: ProcessStage.error,
      message: message,
      seq: nextSeq,
    );
    _hideTimer = Timer(autoHide, () {
      if (mounted && state.seq == nextSeq) {
        state = ProcessStatus(seq: nextSeq);
      }
    });
  }

  void dismiss() {
    _hideTimer?.cancel();
    state = ProcessStatus(seq: state.seq + 1);
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }
}

final processBannerProvider =
    StateNotifierProvider<ProcessBannerNotifier, ProcessStatus>(
        (ref) => ProcessBannerNotifier());

final backendProvider = Provider<VpnBackend>((ref) {
  final b = VpnBackend.create();
  ref.onDispose(() => b.dispose());
  return b;
});

final settingsProvider =
    StateNotifierProvider<SettingsNotifier, AsyncValue<AppSettingsModel>>((ref) {
  return SettingsNotifier(ref);
});

class SettingsNotifier extends StateNotifier<AsyncValue<AppSettingsModel>> {
  final Ref _ref;
  Future<void> _serial = Future.value();

  SettingsNotifier(this._ref) : super(const AsyncValue.loading()) {
    load();
  }

  Future<void> _enqueue(Future<void> Function() task) {
    final next = _serial.then((_) => task(), onError: (_) => task());
    _serial = next.catchError((_) {});
    return next;
  }

  /// Waits for any in-flight [load] or [update] to finish committing to DB.
  Future<void> flush() => _serial;

  Future<void> load() => _enqueue(() async {
        try {
          final s = await _ref.read(databaseProvider).getSettings();
          if (mounted) state = AsyncValue.data(s);
        } catch (e, st) {
          if (mounted) state = AsyncValue.error(e, st);
        }
      });

  Future<void> update(Map<String, Object?> patch) => _enqueue(() async {
        await _ref.read(databaseProvider).updateSettings(patch);
        try {
          final s = await _ref.read(databaseProvider).getSettings();
          if (mounted) state = AsyncValue.data(s);
        } catch (e, st) {
          if (mounted) state = AsyncValue.error(e, st);
        }
      });

  ThemeMode get themeMode {
    final mode = state.valueOrNull?.themeMode ?? 'system';
    switch (mode) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }
}

/// Resolves the currently active/connected [ServerNodeModel] consistently across
/// Home, Subscriptions, and Desktop Tray without falling back to the 1st server
/// when a live node ID was rotated or refreshed.
ServerNodeModel? resolveActiveNode({
  required List<ServerNodeModel> nodes,
  required VpnStatusDto? status,
  required AppSettingsModel? settings,
}) {
  if (nodes.isEmpty) return null;
  final isLive = status != null &&
      (status.state == VpnConnectionState.connected ||
          status.state == VpnConnectionState.connecting ||
          status.state == VpnConnectionState.disconnecting);

  if (isLive) {
    final statusNodeId = status.nodeId;
    if (statusNodeId != null && statusNodeId > 0) {
      final byId = nodes.where((n) => n.id == statusNodeId).firstOrNull;
      if (byId != null) return byId;
    }
    final rawServerName = status.serverName?.trim() ?? '';
    if (rawServerName.isNotEmpty) {
      final normTarget = formatServerDisplayName(rawServerName).trim();
      final preferredSubId = settings?.activeSubscriptionId;
      final searchOrder = preferredSubId != null
          ? [
              ...nodes.where((n) => n.subscriptionId == preferredSubId),
              ...nodes.where((n) => n.subscriptionId != preferredSubId),
            ]
          : nodes;
      for (final n in searchOrder) {
        if (n.name.trim() == rawServerName ||
            formatServerDisplayName(n.name).trim() == normTarget) {
          return n;
        }
      }
    }
  }

  final activeNodeId = settings?.activeNodeId;
  if (activeNodeId != null) {
    final bySettings = nodes.where((n) => n.id == activeNodeId).firstOrNull;
    if (bySettings != null) return bySettings;
  }

  return nodes.firstOrNull;
}

final subscriptionsProvider = FutureProvider<List<SubscriptionModel>>((ref) async {
  return ref.read(databaseProvider).getSubscriptions();
});

final allNodesProvider = FutureProvider<List<ServerNodeModel>>((ref) async {
  return ref.read(databaseProvider).getAllNodes();
});

final vpnStatusProvider = StreamProvider<VpnStatusDto>((ref) async* {
  final backend = ref.read(backendProvider);
  try {
    yield await backend.getStatus();
  } catch (_) {
    yield const VpnStatusDto(state: VpnConnectionState.disconnected);
  }
  yield* backend.watchState();
});

final exitIpProvider =
    StateNotifierProvider<ExitIpNotifier, AsyncValue<String?>>((ref) {
  return ExitIpNotifier(ref);
});

class ExitIpNotifier extends StateNotifier<AsyncValue<String?>> {
  final Ref _ref;
  String? _lastSessionKey;
  int _reqSeq = 0;

  ExitIpNotifier(this._ref) : super(const AsyncValue.data(null)) {
    _ref.listen<AsyncValue<VpnStatusDto>>(vpnStatusProvider, (_, next) {
      final st = next.valueOrNull;
      if (st == null || st.state != VpnConnectionState.connected) {
        _lastSessionKey = null;
        _reqSeq++;
        if (state.valueOrNull != null || state.isLoading) {
          state = const AsyncValue.data(null);
        }
        return;
      }
      final key = '${st.nodeId}:${st.connectedAt}:${st.tunnelMode}';
      if (key == _lastSessionKey) return;
      _lastSessionKey = key;
      unawaited(refresh(httpPort: st.httpPort));
    }, fireImmediately: true);
  }

  Future<void> refresh({int? httpPort}) async {
    final seq = ++_reqSeq;
    final st = _ref.read(vpnStatusProvider).valueOrNull;
    if (st == null || st.state != VpnConnectionState.connected) {
      state = const AsyncValue.data(null);
      return;
    }
    state = const AsyncValue.loading();
    final port = httpPort ?? st.httpPort ?? 10809;
    final ip = await _fetchIpViaProxy(port);
    if (!mounted || seq != _reqSeq) return;
    state = AsyncValue.data(ip);
  }

  Future<String?> _fetchIpViaProxy(int httpPort) async {
    const endpoints = [
      'https://api.ipify.org?format=text',
      'https://ifconfig.me/ip',
      'https://icanhazip.com',
    ];
    for (final raw in endpoints) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5)
        ..findProxy = (_) => 'PROXY 127.0.0.1:$httpPort';
      try {
        final req =
            await client.getUrl(Uri.parse(raw)).timeout(const Duration(seconds: 6));
        req.headers.set('User-Agent', 'FrierenVPN/1.0');
        final resp = await req.close().timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200) {
          final body = (await resp.transform(utf8.decoder).join()).trim();
          final candidate = body.split(RegExp(r'\s+')).first.trim();
          if (InternetAddress.tryParse(candidate) != null) {
            return candidate;
          }
        }
      } catch (_) {
        // try next endpoint
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }
}

final lastTrafficStatsProvider = StateProvider<TrafficStatsDto>((ref) {
  return const TrafficStatsDto();
});

final trafficStatsProvider = StreamProvider<TrafficStatsDto>((ref) async* {
  final backend = ref.read(backendProvider);
  yield ref.read(lastTrafficStatsProvider);
  await for (final stats in backend.watchStats()) {
    ref.read(lastTrafficStatsProvider.notifier).state = stats;
    yield stats;
  }
});

final logsProvider = StateNotifierProvider<LogsNotifier, List<LogEntryDto>>((ref) {
  return LogsNotifier(ref);
});

class LogsNotifier extends StateNotifier<List<LogEntryDto>> {
  final Ref _ref;
  StreamSubscription<LogEntryDto>? _sub;

  LogsNotifier(this._ref) : super([]) {
    _init();
  }

  Future<void> _init() async {
    final backend = _ref.read(backendProvider);
    try {
      final recent = await backend.recentLogs();
      if (mounted) state = recent;
    } catch (_) {}
    _sub = backend.watchLogs().listen((entry) {
      if (!mounted) return;
      final next = [...state, entry];
      state = next.length > 1000 ? next.sublist(next.length - 1000) : next;
    });
  }

  void clear() => state = [];

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final coreVersionProvider = FutureProvider<CoreVersionDto>((ref) async {
  try {
    return await ref.read(backendProvider).getCoreVersion();
  } catch (_) {
    return const CoreVersionDto();
  }
});

final vpnControllerProvider = Provider<VpnController>((ref) {
  final ctrl = VpnController(ref);
  ref.onDispose(ctrl.dispose);
  return ctrl;
});

class XrayReleaseCheckResult {
  final String currentVersion;
  final String latestVersion;
  final String releaseUrl;
  final bool updateAvailable;
  final bool canAutoUpdate;

  const XrayReleaseCheckResult({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseUrl,
    required this.updateAvailable,
    required this.canAutoUpdate,
  });
}

class VpnController {
  final Ref _ref;
  StreamSubscription<DownloadProgressDto>? _progressSub;
  StreamSubscription<VpnStatusDto>? _stateSub;
  bool _foregroundDownloadOwned = false;
  bool _isConnecting = false;
  bool _connectCancelledByUser = false;

  bool get isConnecting => _isConnecting;

  VpnController(this._ref) {
    _progressSub = _backend.watchDownloadProgress().listen(_onDownloadProgress);
    _stateSub = _backend.watchState().listen(_onBackendState);
    unawaited(syncStatusFromBackend());
  }

  /// Re-syncs the active node ID from the live native VPN service (useful on cold start and resume).
  Future<void> syncStatusFromBackend() async {
    try {
      final status = await _backend.getStatus();
      _onBackendState(status);
    } catch (_) {}
  }

  AppDatabase get _db => _ref.read(databaseProvider);
  VpnBackend get _backend => _ref.read(backendProvider);
  ProcessBannerNotifier get _banner => _ref.read(processBannerProvider.notifier);

  void dispose() {
    _progressSub?.cancel();
    _stateSub?.cancel();
  }

  void _onBackendState(VpnStatusDto status) {
    if (status.state != VpnConnectionState.connected &&
        status.state != VpnConnectionState.connecting) {
      return;
    }
    final nodeId = status.nodeId;
    final serverName = status.serverName?.trim() ?? '';
    if ((nodeId == null || nodeId <= 0) && serverName.isEmpty) return;

    final activeId = _ref.read(settingsProvider).valueOrNull?.activeNodeId;
    if (nodeId != null && nodeId > 0 && activeId == nodeId) return;
    Future.microtask(() => _syncActiveNodeFromService(status));
  }

  Future<void> _syncActiveNodeFromService(VpnStatusDto status) async {
    ServerNodeModel? node;
    final nodeId = status.nodeId;
    if (nodeId != null && nodeId > 0) {
      node = await _db.getNodeById(nodeId);
    }
    if (node == null) {
      final rawName = status.serverName?.trim() ?? '';
      if (rawName.isNotEmpty) {
        final norm = formatServerDisplayName(rawName).trim();
        final all = await _db.getAllNodes();
        final preferredSubId =
            _ref.read(settingsProvider).valueOrNull?.activeSubscriptionId;
        final ordered = preferredSubId != null
            ? [
                ...all.where((n) => n.subscriptionId == preferredSubId),
                ...all.where((n) => n.subscriptionId != preferredSubId),
              ]
            : all;
        for (final n in ordered) {
          if (n.name.trim() == rawName ||
              formatServerDisplayName(n.name).trim() == norm) {
            node = n;
            break;
          }
        }
      }
    }
    if (node == null) return;
    final current = _ref.read(settingsProvider).valueOrNull;
    if (current?.activeNodeId == node.id &&
        current?.activeSubscriptionId == node.subscriptionId) {
      return;
    }
    await _ref.read(settingsProvider.notifier).update({
      'active_node_id': node.id,
      'active_subscription_id': node.subscriptionId,
    });
  }

  void _onDownloadProgress(DownloadProgressDto p) {
    if (p.error != null && p.error!.isNotEmpty) {
      if (!_foregroundDownloadOwned) {
        _banner.fail('Ошибка загрузки ${p.label}: ${p.error}');
      }
      return;
    }

    if (p.done) {
      if (p.task == 'geoip') {
        _ref.invalidate(coreVersionProvider);
        if (!_foregroundDownloadOwned) {
          _banner.complete('Geo-базы (geosite.dat, geoip.dat) загружены');
        }
      }
      return;
    }

    final taskTitle = switch (p.task) {
      'subscription' => 'Загружаю подписку...',
      'geosite' => 'Скачиваю geosite.dat...',
      'geoip' => 'Скачиваю geoip.dat...',
      'xray' => 'Обновляю ядро Xray...',
      _ => 'Загружаю ${p.label}...',
    };
    _banner.update(
      taskTitle,
      progress: p.fraction,
      detail: _formatProgressDetail(p),
    );
  }

  String _formatProgressDetail(DownloadProgressDto p) {
    final got = _fmtBytes(p.bytes);
    if (p.totalBytes > 0 && p.percent >= 0) {
      final total = _fmtBytes(p.totalBytes);
      return '${p.percent.toStringAsFixed(0)}% • $got / $total';
    }
    return got;
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> disconnect() async {
    if (_isConnecting) {
      _connectCancelledByUser = true;
    }
    _banner.start('Отключаю VPN...');
    try {
      await _backend.stop();
      _banner.complete('VPN отключён');
    } catch (e) {
      _banner.fail('Ошибка отключения: ${_cleanErr(e)}');
      rethrow;
    }
  }

  Future<void> toggleConnection() async {
    if (_isConnecting) {
      await disconnect();
      return;
    }
    final status = await _backend.getStatus();
    if (status.state == VpnConnectionState.connected ||
        status.state == VpnConnectionState.connecting) {
      await disconnect();
      return;
    }
    await connectSelected();
  }

  Future<String?> _askConflictAction(VpnConflictReportDto conflict) async {
    if (Platform.isWindows) {
      try {
        await windowManager.show();
        await windowManager.focus();
      } catch (_) {}
    }
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return 'ignore';

    final details = <String>[
      if (conflict.interfaces.isNotEmpty)
        'Сетевые интерфейсы: ${conflict.interfaces.join(", ")}',
      if (conflict.processes.isNotEmpty)
        'Процессы: ${conflict.processes.join(", ")}',
      if (conflict.proxyServer.isNotEmpty)
        'Системный прокси: ${conflict.proxyServer}',
    ].join('\n');

    return showDialog<String>(
      context: ctx,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Обнаружен другой активный VPN'),
        content: Text(
          'На устройстве уже запущено стороннее VPN/прокси подключение:\n\n'
          '$details\n\n'
          'Оно может перехватывать трафик или мешать работе FrierenVPN App. '
          'Отключить его и включить FrierenVPN App?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, 'cancel'),
            child: const Text('Отмена'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dlgCtx, 'ignore'),
            child: const Text('Оставить и подключить'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dlgCtx, 'resolve'),
            child: const Text('Выключить и подключить'),
          ),
        ],
      ),
    );
  }

  Future<ServerNodeModel?> _reResolveNode(ServerNodeModel target) async {
    final byId = await _db.getNodeById(target.id);
    if (byId != null) return byId;

    final subNodes = await _db.getNodesForSubscription(target.subscriptionId);
    final candidates = subNodes.isNotEmpty ? subNodes : await _db.getAllNodes();
    if (candidates.isEmpty) return null;

    final targetUri = target.rawUri.trim();
    if (targetUri.isNotEmpty) {
      for (final n in candidates) {
        if (n.rawUri.trim() == targetUri) return n;
      }
    }
    for (final n in candidates) {
      if (n.name == target.name &&
          n.protocol == target.protocol &&
          n.address == target.address &&
          n.port == target.port) {
        return n;
      }
    }
    for (final n in candidates) {
      if (n.protocol == target.protocol &&
          n.address == target.address &&
          n.port == target.port) {
        return n;
      }
    }
    final normTargetName = formatServerDisplayName(target.name).trim();
    for (final n in candidates) {
      if (n.name == target.name ||
          formatServerDisplayName(n.name).trim() == normTargetName) {
        return n;
      }
    }
    return null;
  }

  Future<void> connectSelected({int? nodeId, bool checkConflicts = true}) async {
    await _ref.read(settingsProvider.notifier).flush();
    var settings = await _db.getSettings();
    var targetNodeId = nodeId ?? settings.activeNodeId;
    ServerNodeModel? node;
    if (targetNodeId != null) {
      node = await _db.getNodeById(targetNodeId);
    }
    if (node == null) {
      final all = await _db.getAllNodes();
      if (all.isEmpty) {
        const msg = 'Нет добавленных серверов. Добавьте подписку или ссылку.';
        _banner.fail(msg);
        throw Exception(msg);
      }
      node = all.first;
      targetNodeId = node.id;
    }

    final currentStatus = await _backend.getStatus();
    final isAlreadyRunning = currentStatus.state == VpnConnectionState.connected ||
        currentStatus.state == VpnConnectionState.connecting;

    if (checkConflicts && !isAlreadyRunning) {
      final conflict = await _backend.detectConflicts();
      if (conflict.hasConflict) {
        final action = await _askConflictAction(conflict);
        if (action == null || action == 'cancel') {
          return;
        }
        if (action == 'resolve') {
          _banner.start('Отключаю сторонний VPN...');
          await _backend.resolveConflicts();
        }
      }
    }

    // Re-resolve after any async prompt / conflict resolution in case a background
    // subscription refresh updated or replaced rows in server_nodes.
    final resolvedNode = await _reResolveNode(node);
    if (resolvedNode == null) {
      const msg = 'Выбранный сервер больше не доступен. Выберите другой сервер.';
      _banner.fail(msg);
      throw Exception(msg);
    }
    node = resolvedNode;
    settings = await _db.getSettings();

    await _ref.read(settingsProvider.notifier).update({
      'active_node_id': node.id,
      'active_subscription_id': node.subscriptionId,
    });

    _isConnecting = true;
    _connectCancelledByUser = false;

    _banner.start(
      isAlreadyRunning
          ? 'Переключаюсь на ${node.name}...'
          : 'Подключаюсь к ${node.name}...',
    );

    try {
      final profile =
          await _db.getActiveRoutingProfile(subscriptionId: node.subscriptionId);
      final rules = await _db.getRulesForProfile(profile.id);
      final platform = currentPlatformKey();
      final perAppIds = settings.perAppMode == 'off'
          ? <String>[]
          : await _db.getSelectedPerAppIdentifiers(platform, settings.perAppMode);

      List<Map<String, dynamic>>? switchNodes;
      if (Platform.isAndroid) {
        final subNodes = await _db.getNodesForSubscription(node.subscriptionId);
        final cycleNodes =
            subNodes.length > 1 ? subNodes : await _db.getAllNodes();
        if (cycleNodes.length > 1) {
          switchNodes = cycleNodes
              .map((n) => {
                    'id': n.id,
                    'name': formatServerDisplayName(n.name),
                    'outbound_json': n.decodedOutbound,
                  })
              .toList();
        }
      }

      final subModel = await _db.getSubscriptionById(node.subscriptionId);
      dynamic decodedFullXray;
      if (subModel != null &&
          subModel.isJsonRestricted &&
          subModel.fullXrayJson != null &&
          subModel.fullXrayJson!.trim().isNotEmpty) {
        try {
          decodedFullXray = jsonDecode(subModel.fullXrayJson!);
        } catch (_) {}
      }

      final startReq = <String, dynamic>{
        'node_id': node.id,
        'server_name': formatServerDisplayName(node.name),
        if (switchNodes != null) 'switch_nodes': switchNodes,
        'locale': settings.locale,
        'tunnel_mode': settings.tunnelMode,
        'tun': {
          'mtu': 1500,
          'interface_name': 'FrierenTUN',
          'ipv4_addr': '172.29.0.1/30',
          'ipv6_addr': 'fdfe:dcba:9876::1/126',
        },
        'outbound_json': node.decodedOutbound,
        if (decodedFullXray != null) 'full_xray_json': decodedFullXray,
        'routing': {
          'name': profile.name,
          'global_proxy': profile.globalProxy,
          'route_order': profile.routeOrder,
          'domain_strategy': profile.domainStrategy,
          'geoip_url': profile.geoipUrl,
          'geosite_url': profile.geositeUrl,
          'rules': rules
              .where((r) => r.enabled)
              .map((r) => {
                    'type': r.ruleType,
                    'value': r.value,
                    'action': r.action,
                  })
              .toList(),
        },
        'per_app': {
          'mode': settings.perAppMode,
          'identifiers': perAppIds,
        },
        'dns': {
          'remote_type': profile.remoteDnsType,
          'remote_domain': profile.remoteDnsDomain,
          'remote_ip': profile.remoteDnsIp,
          'domestic_type': profile.domesticDnsType,
          'domestic_domain': profile.domesticDnsDomain,
          'domestic_ip': profile.domesticDnsIp,
          'fake_dns': settings.fakeDnsEnabled,
          'hosts': _safeDecodeHosts(profile.dnsHostsJson),
        },
        'advanced': {
          'fragment': {
            'enabled': settings.fragmentEnabled,
            'packets': settings.fragmentPackets,
            'length': settings.fragmentLength,
            'interval': settings.fragmentInterval,
          },
          'mux': {
            'enabled': settings.muxEnabled,
            'concurrency': settings.muxConcurrency,
          },
          'sniffing': settings.sniffingEnabled,
          'allow_insecure': settings.allowInsecure,
          'ipv6_mode': settings.ipv6Mode,
          'socks_port': settings.socksPort,
          'http_port': settings.httpPort,
          'lan_sharing': settings.lanSharing,
        },
      };

      if (isAlreadyRunning) {
        await _backend.restart(startReq);
      } else {
        await _backend.start(startReq);
      }
      if (!_connectCancelledByUser) {
        _banner.complete('Подключено: ${node.name}');
      }
    } catch (e) {
      final msg = _cleanErr(e);
      if (_connectCancelledByUser || msg.contains('отменено')) {
        _banner.complete('VPN отключён');
        return;
      }
      _banner.fail('Ошибка подключения: $msg');
      rethrow;
    } finally {
      _isConnecting = false;
    }
  }

  Future<String> importRawInput(String raw) async {
    _banner.start('Импортирую конфигурацию...');
    try {
      final settings = await _db.getSettings();
      final parsed = await _backend.parseInput(raw, settings.hwid);
      final type = parsed['type'] as String? ?? 'error';

      switch (type) {
        case 'subscription_url':
          final url = parsed['url'] as String;
          return await addOrRefreshSubscription(url);
        case 'nodes':
          final nodes = parsed['nodes'] as List<dynamic>? ?? [];
          final subId = await _db.saveManualNodes(nodes);
          _invalidateLists();
          final msg = 'Добавлено серверов: ${nodes.length} (группа #$subId)';
          _banner.complete(msg);
          return msg;
        case 'routing':
          final rp = parsed['routing_profile'] as Map<String, dynamic>;
          final autoAct = parsed['auto_activate'] == true;
          await _db.importHappRoutingProfile(rp, autoActivate: autoAct);
          final msg = 'Профиль маршрутизации «${rp['Name'] ?? 'Импорт'}» добавлен';
          _banner.complete(msg);
          return msg;
        case 'per_app':
          final pa = parsed['per_app'] as Map<String, dynamic>?;
          final mode = (pa?['mode'] as String?) ?? 'bypass';
          final ids = (pa?['identifiers'] as List<dynamic>? ?? []).cast<String>();
          final platform = currentPlatformKey();
          await _ref.read(settingsProvider.notifier).update({'per_app_mode': mode});
          for (final id in ids) {
            await _db.togglePerAppRule(
              platform: platform,
              mode: mode,
              identifier: id,
              appName: id,
              enabled: true,
            );
          }
          final msg = 'Список Per-App Proxy обновлён (${ids.length})';
          _banner.complete(msg);
          return msg;
        default:
          throw Exception(parsed['error_message'] ?? 'Неизвестный формат ссылки');
      }
    } catch (e) {
      _banner.fail('Ошибка импорта: ${_cleanErr(e)}');
      rethrow;
    }
  }

  Future<String> addOrRefreshSubscription(
    String url, {
    int? existingSubId,
    String? customUserAgent,
    bool forceHwid = false,
  }) async {
    _foregroundDownloadOwned = true;
    _banner.start('Загружаю подписку...');
    try {
      final settings = await _db.getSettings();
      final osName = currentOsDisplayName();
      final rawModel = Platform.localHostname.trim();
      final deviceModel =
          (rawModel.isEmpty || rawModel.toLowerCase() == 'localhost')
              ? osName
              : rawModel;
      final res = await _backend.fetchSubscription(
        url: url,
        sendHwid: forceHwid || settings.sendHwidDefault,
        headers: {
          'x-hwid': settings.hwid,
          'x-device-os': osName,
          'x-ver-os': Platform.operatingSystemVersion,
          'x-device-model': deviceModel,
          'user_agent': customUserAgent ?? 'FrierenVPN/1.0.0 ($osName)',
        },
      );

      final liveStatus = await _backend.getStatus().catchError(
            (_) => const VpnStatusDto(state: VpnConnectionState.disconnected),
          );
      final isLiveTunnel = liveStatus.state == VpnConnectionState.connected ||
          liveStatus.state == VpnConnectionState.connecting;
      final liveNodeHint = isLiveTunnel ? liveStatus.nodeId : null;
      final liveServerNameHint = isLiveTunnel ? liveStatus.serverName : null;
      final subId = await _db.saveSubscriptionResult(
        res,
        existingSubId: existingSubId,
        activeNodeIdHint: liveNodeHint,
        activeServerNameHint: liveServerNameHint,
      );
      // Reload settingsProvider so its activeNodeId matches the newly inserted server_nodes IDs
      // before allNodesProvider rebuilds (otherwise UI misses the match and jumps to the 1st server).
      await _ref.read(settingsProvider.notifier).load();
      _invalidateLists();

      final meta = res['meta'] as Map<String, dynamic>? ?? {};
      final nodes = res['nodes'] as List<dynamic>? ?? [];
      final routing = res['routing_profile'] as Map<String, dynamic>?;
      if (existingSubId == null) {
        final frag = meta['fragment'] as Map<String, dynamic>?;
        if (frag != null && frag['enabled'] == true) {
          await _ref.read(settingsProvider.notifier).update({
            'fragment_enabled': 1,
            if ((frag['packets'] as String?)?.isNotEmpty == true)
              'fragment_packets': frag['packets'],
            if ((frag['length'] as String?)?.isNotEmpty == true)
              'fragment_length': frag['length'],
            if ((frag['interval'] as String?)?.isNotEmpty == true)
              'fragment_interval': frag['interval'],
          });
        }
        if (Platform.isAndroid) {
          final pa = meta['per_app'] as Map<String, dynamic>?;
          final paMode = (pa?['mode'] as String?)?.toLowerCase();
          if (pa != null &&
              (paMode == 'off' || paMode == 'allow' || paMode == 'bypass')) {
            await _ref.read(settingsProvider.notifier).update({'per_app_mode': paMode});
            final ids = (pa['identifiers'] as List<dynamic>? ?? []).cast<String>();
            for (final id in ids) {
              await _db.togglePerAppRule(
                platform: currentPlatformKey(),
                mode: paMode!,
                identifier: id,
                appName: id,
                enabled: true,
              );
            }
          }
        }
      }
      final geositeUrl = routing?['Geositeurl'] as String?;
      final geoipUrl = routing?['Geoipurl'] as String?;

      var geoWarn = '';
      try {
        final geoStatus = await _backend.getGeoStatus(
          geositeUrl: geositeUrl,
          geoipUrl: geoipUrl,
        );
        final missingGeoFiles = !geoStatus.geoipExists || !geoStatus.geositeExists;
        // On refresh (existingSubId != null), do not re-download geo databases if valid ones already exist on disk.
        final shouldDownloadGeo = missingGeoFiles ||
            (existingSubId == null && geoStatus.needsUpdate);
        if (shouldDownloadGeo) {
          _banner.update('Подписка сохранена, скачиваю Geo-базы...');
          await _backend.updateGeoFiles(
            geositeUrl: geositeUrl,
            geoipUrl: geoipUrl,
          );
          _ref.invalidate(coreVersionProvider);
        }
      } catch (e) {
        geoWarn = ' (Geo-базы позже: ${_cleanErr(e)})';
      }

      final msg =
          'Подписка «${meta['title'] ?? url}» обновлена (${nodes.length} серверов)$geoWarn';
      _banner.complete(msg);
      if (meta['ping_on_open'] == true && nodes.isNotEmpty) {
        unawaited(pingSubscription(subId));
      }
      return msg;
    } catch (e) {
      _banner.fail('Ошибка обновления подписки: ${_cleanErr(e)}');
      rethrow;
    } finally {
      _foregroundDownloadOwned = false;
    }
  }

  Future<void> updateGeoFiles({String? geositeUrl, String? geoipUrl}) async {
    _foregroundDownloadOwned = true;
    _banner.start('Скачиваю geoip.dat и geosite.dat...');
    try {
      await _backend.updateGeoFiles(geositeUrl: geositeUrl, geoipUrl: geoipUrl);
      _ref.invalidate(coreVersionProvider);
      _banner.complete('Geo-базы (geosite.dat, geoip.dat) обновлены');
    } catch (e) {
      _banner.fail('Ошибка загрузки Geo-баз: ${_cleanErr(e)}');
      rethrow;
    } finally {
      _foregroundDownloadOwned = false;
    }
  }

  String? _findUpdateXrayScript() {
    if (!Platform.isWindows) return null;
    final candidates = <String>[
      p.join(Directory.current.path, 'scripts', 'update_xray.ps1'),
      p.join(Directory.current.parent.path, 'scripts', 'update_xray.ps1'),
    ];
    var dir = Directory(p.dirname(Platform.resolvedExecutable));
    for (var i = 0; i < 8; i++) {
      candidates.add(p.join(dir.path, 'scripts', 'update_xray.ps1'));
      candidates.add(p.join(dir.path, 'frieren_app', 'scripts', 'update_xray.ps1'));
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  Future<XrayReleaseCheckResult> checkXrayUpdate() async {
    _banner.start('Проверяю обновления Xray-core...');
    try {
      final info = await _backend.getCoreVersion();
      final resp = await http
          .get(
            Uri.parse('https://api.github.com/repos/XTLS/Xray-core/releases/latest'),
            headers: {'User-Agent': 'FrierenVPN/1.0.0'},
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        throw Exception('GitHub API HTTP ${resp.statusCode}');
      }
      final body = jsonDecode(resp.body) as Map<String, dynamic>;
      final latestTag = (body['tag_name'] as String? ?? '').trim();
      final htmlUrl = (body['html_url'] as String? ??
              'https://github.com/XTLS/Xray-core/releases')
          .trim();
      final isNewer = _isVersionNewer(latestTag, info.xrayVersion);
      if (isNewer) {
        _banner.complete('Доступен Xray-core $latestTag (текущий ${info.xrayVersion})');
      } else {
        _banner.complete('Xray-core актуален (${info.xrayVersion})');
      }
      return XrayReleaseCheckResult(
        currentVersion: info.xrayVersion,
        latestVersion: latestTag,
        releaseUrl: htmlUrl,
        updateAvailable: isNewer,
        canAutoUpdate: _findUpdateXrayScript() != null,
      );
    } catch (e) {
      _banner.fail('Не удалось проверить Xray-core: ${_cleanErr(e)}');
      rethrow;
    }
  }

  Future<void> runXrayCoreUpdate({String targetVersion = 'latest'}) async {
    final script = _findUpdateXrayScript();
    if (script == null) {
      throw Exception('Скрипт scripts/update_xray.ps1 не найден');
    }
    _banner.start('Обновляю Xray-core до $targetVersion...', detail: 'Останавливаю службу и обновляю Go-зависимости');
    try {
      final status = await _backend.getStatus();
      if (status.state == VpnConnectionState.connected ||
          status.state == VpnConnectionState.connecting) {
        await _backend.stop();
      }
      final proc = await Process.run(
        'powershell',
        ['-ExecutionPolicy', 'Bypass', '-File', script, '-Version', targetVersion, '-Windows'],
        workingDirectory: p.dirname(p.dirname(script)),
      );
      if (proc.exitCode != 0) {
        final errOut = proc.stderr.toString().trim();
        throw Exception(errOut.isNotEmpty ? errOut : proc.stdout.toString().trim());
      }
      _banner.update('Перезапускаю службу ядра...');
      await _backend.reconnectCore();
      _ref.invalidate(coreVersionProvider);
      final updated = await _backend.getCoreVersion();
      _banner.complete('Xray-core обновлён до ${updated.xrayVersion}');
    } catch (e) {
      _banner.fail('Ошибка обновления Xray-core: ${_cleanErr(e)}');
      rethrow;
    }
  }

  static bool _isVersionNewer(String candidateRaw, String currentRaw) {
    List<int> parseParts(String s) => s
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('.')
        .map((part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final cand = parseParts(candidateRaw);
    final cur = parseParts(currentRaw);
    if (cand.isEmpty || cur.isEmpty) return false;
    final len = cand.length > cur.length ? cand.length : cur.length;
    for (var i = 0; i < len; i++) {
      final a = i < cand.length ? cand[i] : 0;
      final b = i < cur.length ? cur[i] : 0;
      if (a != b) return a > b;
    }
    return false;
  }

  Future<void> pingSingleNode(int nodeId) async {
    final node = await _db.getNodeById(nodeId);
    if (node == null) return;
    final settings = await _db.getSettings();
    try {
      final results = await _backend
          .pingBatch(
            pingType: settings.pingType,
            testUrl: settings.pingTestUrl,
            nodes: [node],
            allowInsecure: settings.allowInsecure,
          )
          .timeout(const Duration(seconds: 15));
      await _db.updateNodePings(results, settings.pingType);
      _ref.invalidate(allNodesProvider);
    } catch (_) {}
  }

  Future<void> pingSubscription(int subId) async {
    final nodes = await _db.getNodesForSubscription(subId);
    await _runStreamingPing(nodes, 'Проверяю пинг (${nodes.length} серв.)...');
  }

  Future<void> pingAllNodes() async {
    final nodes = await _db.getAllNodes();
    await _runStreamingPing(nodes, 'Проверяю пинг всех серверов (${nodes.length})...');
  }

  Future<void> _runStreamingPing(List<ServerNodeModel> nodes, String initialLabel) async {
    if (nodes.isEmpty) return;
    final settings = await _db.getSettings();
    final targetIds = nodes.map((n) => n.id).toSet();
    final total = nodes.length;

    _banner.start(initialLabel, progress: 0.0);

    var lastUiRefreshMs = 0;
    var pendingUiRefresh = false;
    Timer? debounceTimer;

    void scheduleUiRefresh({bool force = false}) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (force || nowMs - lastUiRefreshMs >= 110) {
        debounceTimer?.cancel();
        pendingUiRefresh = false;
        lastUiRefreshMs = nowMs;
        _ref.invalidate(allNodesProvider);
        return;
      }
      if (!pendingUiRefresh) {
        pendingUiRefresh = true;
        debounceTimer = Timer(const Duration(milliseconds: 110), () {
          pendingUiRefresh = false;
          lastUiRefreshMs = DateTime.now().millisecondsSinceEpoch;
          _ref.invalidate(allNodesProvider);
        });
      }
    }

    final liveUpdates = <Future<void>>[];
    final sub = _backend.watchPingResults().listen((ev) {
      if (!targetIds.contains(ev.nodeId)) return;
      final done = ev.doneCount.clamp(0, total);
      _banner.update(
        'Проверяю пинг ($done/$total)...',
        progress: total > 0 ? done / total : null,
      );
      liveUpdates.add(
        _db.updateSingleNodePing(ev.nodeId, ev.ms, settings.pingType).then((_) {
          scheduleUiRefresh(force: done >= total || done == 1);
        }),
      );
    });

    try {
      final results = await _backend
          .pingBatch(
            pingType: settings.pingType,
            testUrl: settings.pingTestUrl,
            nodes: nodes,
            allowInsecure: settings.allowInsecure,
          )
          .timeout(const Duration(seconds: 55));
      await Future.wait(liveUpdates);
      await _db.updateNodePings(results, settings.pingType);
      _ref.invalidate(allNodesProvider);
      final okCount = results.values.where((v) => v > 0).length;
      _banner.complete('Пинг завершён ($okCount/$total доступно)');
    } catch (e) {
      _ref.invalidate(allNodesProvider);
      _banner.fail('Ошибка проверки пинга: ${_cleanErr(e)}');
      rethrow;
    } finally {
      debounceTimer?.cancel();
      await sub.cancel();
    }
  }

  Future<ServerNodeModel?> pickFastestNode() async {
    await pingAllNodes();
    final nodes = await _db.getAllNodes();
    final reachable = nodes.where((n) => (n.lastPingMs ?? -1) > 0).toList();
    if (reachable.isEmpty) {
      _banner.fail('Доступные серверы не найдены');
      return null;
    }
    reachable.sort((a, b) => a.lastPingMs!.compareTo(b.lastPingMs!));
    final best = reachable.first;
    await _ref.read(settingsProvider.notifier).update({
      'active_node_id': best.id,
      'active_subscription_id': best.subscriptionId,
    });
    _banner.update('Подключаюсь к быстрейшему: ${best.name} (${best.lastPingMs} ms)...');
    await connectSelected(nodeId: best.id);
    return best;
  }

  Future<void> runStartupAutomation() async {
    final settings = await _db.getSettings();
    final subs = await _db.getSubscriptions();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    for (final s in subs) {
      if (s.url == null) continue;
      final due = s.lastUpdatedAt == null ||
          (now - s.lastUpdatedAt!) >= s.updateIntervalHours * 3600;
      if (s.autoUpdateOnOpen || due) {
        try {
          await addOrRefreshSubscription(
            s.url!,
            existingSubId: s.id,
            customUserAgent: s.customUserAgent,
            forceHwid: s.alwaysHwid,
          );
        } catch (_) {
          _banner.dismiss();
        }
      }
    }
    if (settings.pingOnLaunch) {
      unawaited(pingAllNodes());
    }
  }

  Future<void> deleteSubscription(int subId) async {
    _banner.start('Удаляю подписку...');
    try {
      final status = await _backend.getStatus();
      if (status.state == VpnConnectionState.connected ||
          status.state == VpnConnectionState.connecting) {
        if (status.nodeId != null) {
          final active = await _db.getNodeById(status.nodeId!);
          if (active != null && active.subscriptionId == subId) {
            await _backend.stop();
          }
        }
      }
      await _db.deleteSubscription(subId);
      await _ref.read(settingsProvider.notifier).load();
      _invalidateLists();
      _banner.complete('Подписка удалена');
    } catch (e) {
      _banner.fail('Ошибка удаления: ${_cleanErr(e)}');
      rethrow;
    }
  }

  String _cleanErr(Object e) => e.toString().replaceFirst('Exception: ', '');

  Map<String, dynamic> _safeDecodeHosts(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return <String, dynamic>{};
  }

  void _invalidateLists() {
    _ref.invalidate(subscriptionsProvider);
    _ref.invalidate(allNodesProvider);
  }
}
