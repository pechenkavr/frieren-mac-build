import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'dto/models.dart';
import 'vpn_backend.dart';

/// Bridges Flutter UI to Kotlin FrierenVpnService + gomobile libfrierencore.aar.
class AndroidVpnBackend implements VpnBackend {
  static const _method = MethodChannel('vpn.frieren.app/methods');
  static const _stateEvents = EventChannel('vpn.frieren.app/state');
  static const _statsEvents = EventChannel('vpn.frieren.app/stats');
  static const _logEvents = EventChannel('vpn.frieren.app/logs');
  static const _progressEvents = EventChannel('vpn.frieren.app/progress');

  final _stateCtrl = StreamController<VpnStatusDto>.broadcast();
  final _statsCtrl = StreamController<TrafficStatsDto>.broadcast();
  final _logCtrl = StreamController<LogEntryDto>.broadcast();
  final _progressCtrl = StreamController<DownloadProgressDto>.broadcast();
  final _pingCtrl = StreamController<PingResultDto>.broadcast();

  StreamSubscription? _subState;
  StreamSubscription? _subStats;
  StreamSubscription? _subLogs;
  StreamSubscription? _subProgress;
  String _geoDir = '';
  VpnStatusDto _lastStatus = const VpnStatusDto(state: VpnConnectionState.disconnected);
  Completer<VpnStatusDto>? _pendingStart;

  @override
  Future<void> init() async {
    final supportDir = await getApplicationSupportDirectory();
    _geoDir = p.join(supportDir.path, 'geo');
    await _method.invokeMethod('initCore', {'geo_dir': _geoDir});

    _subState = _stateEvents.receiveBroadcastStream().listen((event) {
      if (event is String && event.isNotEmpty) {
        final dto = VpnStatusDto.fromJson(jsonDecode(event) as Map<String, dynamic>);
        _lastStatus = dto;
        _stateCtrl.add(dto);
        if (_pendingStart != null && !_pendingStart!.isCompleted) {
          if (dto.state == VpnConnectionState.connected ||
              dto.state == VpnConnectionState.error) {
            _pendingStart!.complete(dto);
          }
        }
      }
    });
    _subStats = _statsEvents.receiveBroadcastStream().listen((event) {
      if (event is String && event.isNotEmpty) {
        _statsCtrl.add(TrafficStatsDto.fromJson(jsonDecode(event) as Map<String, dynamic>));
      }
    });
    _subLogs = _logEvents.receiveBroadcastStream().listen((event) {
      if (event is String && event.isNotEmpty) {
        _logCtrl.add(LogEntryDto.fromJson(jsonDecode(event) as Map<String, dynamic>));
      }
    });
    _subProgress = _progressEvents.receiveBroadcastStream().listen((event) {
      if (event is String && event.isNotEmpty) {
        final decoded = jsonDecode(event) as Map<String, dynamic>;
        if (decoded['task'] == 'ping_result') {
          _pingCtrl.add(PingResultDto.fromJson(decoded));
        } else {
          _progressCtrl.add(DownloadProgressDto.fromJson(decoded));
        }
      }
    });
  }

  @override
  Future<VpnStatusDto> start(Map<String, dynamic> startRequest) async {
    final routing = Map<String, dynamic>.from(startRequest['routing'] as Map? ?? {});
    routing['geo_dir'] = _geoDir;
    startRequest['routing'] = routing;

    if (_pendingStart != null && !_pendingStart!.isCompleted) {
      _pendingStart!.complete(const VpnStatusDto(
        state: VpnConnectionState.error,
        errorMessage: 'подключение отменено',
      ));
    }
    final completer = Completer<VpnStatusDto>();
    _pendingStart = completer;

    final raw = await _method.invokeMethod<String>('startVpn', {
      'request_json': jsonEncode(startRequest),
    });
    final initial = _decodeStatus(raw);
    if (initial.state == VpnConnectionState.error) {
      if (!completer.isCompleted) completer.complete(initial);
      if (identical(_pendingStart, completer)) {
        _pendingStart = null;
      }
      throw Exception(initial.errorMessage ?? 'Ошибка запуска VPN');
    }

    final finalStatus = await completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => _lastStatus,
    );
    if (identical(_pendingStart, completer)) {
      _pendingStart = null;
    }
    if (finalStatus.state == VpnConnectionState.error) {
      throw Exception(finalStatus.errorMessage ?? 'Ошибка запуска VPN');
    }
    return finalStatus;
  }

  @override
  Future<VpnStatusDto> stop() async {
    if (_pendingStart != null && !_pendingStart!.isCompleted) {
      _pendingStart!.complete(const VpnStatusDto(
        state: VpnConnectionState.error,
        errorMessage: 'подключение отменено',
      ));
      _pendingStart = null;
    }
    final alreadyDisconnected = _lastStatus.state == VpnConnectionState.disconnected;
    final waiter = alreadyDisconnected
        ? null
        : _stateCtrl.stream
            .firstWhere((s) =>
                s.state == VpnConnectionState.disconnected ||
                s.state == VpnConnectionState.error)
            .timeout(
              const Duration(seconds: 3),
              onTimeout: () => const VpnStatusDto(state: VpnConnectionState.disconnected),
            );
    final raw = await _method.invokeMethod<String>('stopVpn');
    if (waiter != null) {
      await waiter;
    }
    _lastStatus = const VpnStatusDto(state: VpnConnectionState.disconnected);
    return _decodeStatus(raw);
  }

  @override
  Future<VpnStatusDto> restart(Map<String, dynamic> startRequest) async {
    await stop();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    return start(startRequest);
  }

  @override
  Future<VpnStatusDto> getStatus() async {
    final raw = await _method.invokeMethod<String>('getStatus');
    return _decodeStatus(raw);
  }

  @override
  Stream<VpnStatusDto> watchState() => _stateCtrl.stream;

  @override
  Stream<TrafficStatsDto> watchStats() => _statsCtrl.stream;

  @override
  Stream<LogEntryDto> watchLogs() => _logCtrl.stream;

  @override
  Stream<DownloadProgressDto> watchDownloadProgress() => _progressCtrl.stream;

  @override
  Stream<PingResultDto> watchPingResults() => _pingCtrl.stream;

  @override
  Future<CoreVersionDto> getCoreVersion() async {
    final raw = await _method.invokeMethod<String>('coreVersion');
    if (raw == null || raw.isEmpty) return const CoreVersionDto();
    return CoreVersionDto.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  @override
  Future<GeoStatusDto> getGeoStatus({String? geositeUrl, String? geoipUrl}) async {
    final ipFile = File(p.join(_geoDir, 'geoip.dat'));
    final siteFile = File(p.join(_geoDir, 'geosite.dat'));
    final ipOk = await ipFile.exists() && await ipFile.length() > 0;
    final siteOk = await siteFile.exists() && await siteFile.length() > 0;
    bool needs = !ipOk || !siteOk;
    final hasCustom = (geositeUrl != null && geositeUrl.isNotEmpty) ||
        (geoipUrl != null && geoipUrl.isNotEmpty);
    if (!needs && hasCustom) {
      final marker = File(p.join(_geoDir, '.geo_source'));
      if (await marker.exists()) {
        final effSite = (geositeUrl != null && geositeUrl.isNotEmpty)
            ? geositeUrl
            : 'https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat';
        final effIp = (geoipUrl != null && geoipUrl.isNotEmpty)
            ? geoipUrl
            : 'https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat';
        final saved = await marker.readAsString();
        needs = saved != '$effSite|$effIp';
      } else {
        needs = true;
      }
    }
    return GeoStatusDto(
      geoDir: _geoDir,
      geoipExists: ipOk,
      geositeExists: siteOk,
      needsUpdate: needs,
    );
  }

  @override
  Future<void> reconnectCore() async {}

  @override
  Future<List<LogEntryDto>> recentLogs() async {
    final raw = await _method.invokeMethod<String>('recentLogs');
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => LogEntryDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> parseInput(String rawInput, String localHWID) async {
    final raw = await _method.invokeMethod<String>('parseInput', {
      'raw_input': rawInput,
      'local_hwid': localHWID,
    });
    return jsonDecode(raw ?? '{}') as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> fetchSubscription({
    required String url,
    required bool sendHwid,
    required Map<String, String> headers,
  }) async {
    final raw = await _method.invokeMethod<String>('fetchSubscription', {
      'request_json': jsonEncode({
        'url': url,
        'send_hwid': sendHwid,
        'headers': headers,
      }),
    });
    final decoded = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
    if (decoded.containsKey('error')) {
      throw Exception(decoded['error']);
    }
    return decoded;
  }

  @override
  Future<Map<int, int>> pingBatch({
    required String pingType,
    required String testUrl,
    required List<ServerNodeModel> nodes,
    bool allowInsecure = false,
  }) async {
    final raw = await _method.invokeMethod<String>('pingBatch', {
      'request_json': jsonEncode({
        'ping_type': pingType,
        'test_url': testUrl,
        'timeout_ms': 7000,
        'concurrency': 6,
        'allow_insecure': allowInsecure,
        'nodes': nodes
            .map((n) => {
                  'id': n.id,
                  'address': n.address,
                  'port': n.port,
                  'outbound_json': n.decodedOutbound,
                })
            .toList(),
      }),
    }).timeout(const Duration(seconds: 50));
    final decoded = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
    final rawMap = decoded['results'] as Map<String, dynamic>? ?? {};
    return rawMap.map((k, v) => MapEntry(int.parse(k), (v as num).toInt()));
  }

  @override
  Future<void> updateGeoFiles({String? geositeUrl, String? geoipUrl}) async {
    final raw = await _method.invokeMethod<String>('updateGeoFiles', {
      'geosite_url': geositeUrl ?? '',
      'geoip_url': geoipUrl ?? '',
      'target_dir': _geoDir,
    });
    final decoded = jsonDecode(raw ?? '{}') as Map<String, dynamic>;
    if (decoded.containsKey('error')) {
      throw Exception(decoded['error']);
    }
  }

  @override
  Future<VpnConflictReportDto> detectConflicts() async =>
      const VpnConflictReportDto();

  @override
  Future<void> resolveConflicts() async {}

  @override
  Future<List<InstalledAppInfo>> getInstalledApps() async {
    final raw = await _method.invokeMethod<String>('getInstalledApps');
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => InstalledAppInfo.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<void> dispose() async {
    await _subState?.cancel();
    await _subStats?.cancel();
    await _subLogs?.cancel();
    await _subProgress?.cancel();
    await _stateCtrl.close();
    await _statsCtrl.close();
    await _logCtrl.close();
    await _progressCtrl.close();
    await _pingCtrl.close();
  }

  VpnStatusDto _decodeStatus(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const VpnStatusDto(state: VpnConnectionState.disconnected);
    }
    final map = jsonDecode(raw) as Map<String, dynamic>;
    if (map.containsKey('error')) {
      return VpnStatusDto(
        state: VpnConnectionState.error,
        errorCode: 'ANDROID_BRIDGE',
        errorMessage: map['error'] as String?,
      );
    }
    return VpnStatusDto.fromJson(map);
  }
}
