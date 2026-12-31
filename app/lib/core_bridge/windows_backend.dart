import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'dto/models.dart';
import 'vpn_backend.dart';

/// Communicates with frieren-service.exe over local loopback TCP JSON-RPC 2.0 (NDJSON).
/// Automatically locates and launches frieren-service.exe if the service is not running.
class WindowsVpnBackend implements VpnBackend {
  static const String coreHost = '127.0.0.1';
  static const int corePort = 47912;

  final _stateCtrl = StreamController<VpnStatusDto>.broadcast();
  final _statsCtrl = StreamController<TrafficStatsDto>.broadcast();
  final _logCtrl = StreamController<LogEntryDto>.broadcast();
  final _progressCtrl = StreamController<DownloadProgressDto>.broadcast();
  final _pingCtrl = StreamController<PingResultDto>.broadcast();

  final Map<int, Completer<dynamic>> _pending = {};
  int _nextId = 1;
  Socket? _socket;
  StreamSubscription<String>? _sub;
  String _geoDir = '';
  String _appSupportDir = '';
  Process? _spawnedCore;
  Future<void>? _connectingFuture;

  @override
  Future<void> init() async {
    final supportDir = await getApplicationSupportDirectory();
    _appSupportDir = supportDir.path;
    _geoDir = p.join(supportDir.path, 'geo');
    await Directory(_geoDir).create(recursive: true);
    await _ensureServiceConnected();
  }

  Future<void> _ensureServiceConnected() {
    if (_socket != null) return Future.value();
    _connectingFuture ??= _connectWithAutoStart().whenComplete(() {
      _connectingFuture = null;
    });
    return _connectingFuture!;
  }

  Future<void> _connectWithAutoStart() async {
    if (_appSupportDir.isEmpty || _geoDir.isEmpty) {
      final supportDir = await getApplicationSupportDirectory();
      _appSupportDir = supportDir.path;
      _geoDir = p.join(supportDir.path, 'geo');
      await Directory(_geoDir).create(recursive: true);
    }
    if (await _tryConnectTcp()) {
      return;
    }

    final exePath = _findCoreServiceBinary();
    final binName = Platform.isWindows ? 'frieren-service.exe' : 'frieren-service';
    if (exePath == null) {
      throw Exception(
        'Не найден $binName. Соберите ядро FrierenVPN для текущей ОС.',
      );
    }

    if (!Platform.isWindows) {
      try {
        Process.runSync('chmod', ['+x', exePath]);
      } catch (_) {}
    }

    _spawnedCore = await Process.start(
      exePath,
      ['-console', '-geodir', _geoDir, '-parent-pid', '$pid'],
      workingDirectory: p.dirname(exePath),
      mode: ProcessStartMode.detached,
    );

    for (var i = 0; i < 20; i++) {
      await Future.delayed(const Duration(milliseconds: 200));
      if (await _tryConnectTcp()) {
        return;
      }
    }

    throw Exception('Не удалось подключиться к FrierenVPN Core ($coreHost:$corePort)');
  }

  String? _findCoreServiceBinary() {
    final appDir = p.dirname(Platform.resolvedExecutable);
    final binName = Platform.isWindows ? 'frieren-service.exe' : 'frieren-service';
    final candidates = <String>[
      p.join(appDir, 'core', binName),
      p.join(p.dirname(appDir), 'Resources', 'core', binName),
      p.join(appDir, binName),
      if (_appSupportDir.isNotEmpty)
        p.join(_appSupportDir, 'core', binName),
      p.join(Directory.current.path, 'core', 'build', binName),
      p.join(Directory.current.parent.path, 'core', 'build', binName),
    ];

    var dir = Directory(appDir);
    for (var i = 0; i < 7; i++) {
      candidates.add(p.join(dir.path, 'core', 'build', binName));
      candidates.add(p.join(dir.path, 'frieren_app', 'core', 'build', binName));
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }

    for (final c in candidates) {
      if (File(c).existsSync()) {
        return c;
      }
    }
    return null;
  }

  Future<bool> _tryConnectTcp() async {
    try {
      final sock = await Socket.connect(
        coreHost,
        corePort,
        timeout: const Duration(milliseconds: 700),
      );
      _socket = sock;
      _sub = utf8.decoder
          .bind(sock)
          .transform(const LineSplitter())
          .listen(
            (line) {
              final trimmed = line.trim();
              if (trimmed.isEmpty) return;
              try {
                final decoded = jsonDecode(trimmed) as Map<String, dynamic>;
                _handleIncomingJson(decoded);
              } catch (_) {}
            },
            onError: (err) {
              _handleDisconnect(err.toString());
            },
            onDone: () {
              _handleDisconnect('соединение закрыто');
            },
          );
      return true;
    } catch (_) {
      return false;
    }
  }

  void _handleDisconnect(String reason) {
    _socket = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(Exception('Потеряна связь с ядром: $reason'));
      }
    }
    _pending.clear();
    if (!_stateCtrl.isClosed) {
      _stateCtrl.add(const VpnStatusDto(state: VpnConnectionState.disconnected));
    }
  }

  void _handleIncomingJson(Map<String, dynamic> msg) {
    if (msg.containsKey('id') && msg['id'] != null) {
      final id = (msg['id'] as num).toInt();
      final completer = _pending.remove(id);
      if (completer == null) return;
      if (msg['error'] != null) {
        final err = msg['error'] as Map<String, dynamic>;
        completer.completeError(Exception(err['message'] ?? 'RPC error'));
      } else {
        completer.complete(msg['result']);
      }
      return;
    }

    final method = msg['method'] as String?;
    final params = msg['params'];
    if (method == null || params is! Map<String, dynamic>) return;

    switch (method) {
      case 'event.vpn_state':
        _stateCtrl.add(VpnStatusDto.fromJson(params));
        break;
      case 'event.traffic_stats':
        _statsCtrl.add(TrafficStatsDto.fromJson(params));
        break;
      case 'event.log_line':
        _logCtrl.add(LogEntryDto.fromJson(params));
        break;
      case 'event.download_progress':
        _progressCtrl.add(DownloadProgressDto.fromJson(params));
        break;
      case 'event.ping_result':
        _pingCtrl.add(PingResultDto.fromJson(params));
        break;
    }
  }

  Future<dynamic> _call(
    String method, [
    Map<String, dynamic>? params,
    Duration timeout = const Duration(seconds: 25),
  ]) async {
    await _ensureServiceConnected();
    final sock = _socket;
    if (sock == null) {
      throw Exception('Нет подключения к ядру FrierenVPN');
    }

    final id = _nextId++;
    final completer = Completer<dynamic>();
    _pending[id] = completer;

    final payload = jsonEncode({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params ?? <String, dynamic>{},
    });
    sock.writeln(payload);

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw TimeoutException('RPC timeout: $method');
      },
    );
  }

  @override
  Future<VpnStatusDto> start(Map<String, dynamic> startRequest) async {
    final routing = Map<String, dynamic>.from(startRequest['routing'] as Map? ?? {});
    routing['geo_dir'] = _geoDir;
    startRequest['routing'] = routing;

    final res = await _call('vpn.start', startRequest) as Map<String, dynamic>;
    final dto = VpnStatusDto.fromJson(res);
    _stateCtrl.add(dto);
    _statsCtrl.add(const TrafficStatsDto());
    return dto;
  }

  @override
  Future<VpnStatusDto> stop() async {
    final res = await _call('vpn.stop', null, const Duration(seconds: 6))
        as Map<String, dynamic>;
    final dto = VpnStatusDto.fromJson(res);
    _stateCtrl.add(dto);
    _statsCtrl.add(const TrafficStatsDto());
    return dto;
  }

  @override
  Future<VpnStatusDto> restart(Map<String, dynamic> startRequest) async {
    final routing = Map<String, dynamic>.from(startRequest['routing'] as Map? ?? {});
    routing['geo_dir'] = _geoDir;
    startRequest['routing'] = routing;

    final res = await _call('vpn.restart', startRequest) as Map<String, dynamic>;
    final dto = VpnStatusDto.fromJson(res);
    _stateCtrl.add(dto);
    return dto;
  }

  @override
  Future<VpnStatusDto> getStatus() async {
    final res = await _call('vpn.status') as Map<String, dynamic>;
    final dto = VpnStatusDto.fromJson(res);
    _stateCtrl.add(dto);
    return dto;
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
    final res = await _call('core.version') as Map<String, dynamic>;
    return CoreVersionDto.fromJson(res);
  }

  @override
  Future<GeoStatusDto> getGeoStatus({String? geositeUrl, String? geoipUrl}) async {
    final res = await _call('geo.status', {
      'target_dir': _geoDir,
      'geosite_url': geositeUrl ?? '',
      'geoip_url': geoipUrl ?? '',
    }) as Map<String, dynamic>;
    return GeoStatusDto.fromJson(res);
  }

  @override
  Future<void> reconnectCore() async {
    await _sub?.cancel();
    _sub = null;
    await _socket?.close();
    _socket = null;
    _spawnedCore = null;
    await _ensureServiceConnected();
  }

  @override
  Future<List<LogEntryDto>> recentLogs() async {
    final res = await _call('logs.recent') as List<dynamic>? ?? [];
    return res
        .map((e) => LogEntryDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> parseInput(String rawInput, String localHWID) async {
    final res = await _call('import.parse', {
      'raw_input': rawInput,
      'local_hwid': localHWID,
    });
    return res as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> fetchSubscription({
    required String url,
    required bool sendHwid,
    required Map<String, String> headers,
  }) async {
    final res = await _call('subscription.fetch', {
      'url': url,
      'send_hwid': sendHwid,
      'headers': headers,
    });
    return res as Map<String, dynamic>;
  }

  @override
  Future<Map<int, int>> pingBatch({
    required String pingType,
    required String testUrl,
    required List<ServerNodeModel> nodes,
    bool allowInsecure = false,
  }) async {
    final res = await _call(
      'ping.batch',
      {
        'ping_type': pingType,
        'test_url': testUrl,
        'timeout_ms': 6500,
        'concurrency': 12,
        'allow_insecure': allowInsecure,
        'nodes': nodes
            .map((n) => {
                  'id': n.id,
                  'address': n.address,
                  'port': n.port,
                  'outbound_json': n.decodedOutbound,
                })
            .toList(),
      },
      const Duration(seconds: 55),
    ) as Map<String, dynamic>;
    final rawMap = res['results'] as Map<String, dynamic>? ?? {};
    return rawMap.map((k, v) => MapEntry(int.parse(k), (v as num).toInt()));
  }

  @override
  Future<void> updateGeoFiles({String? geositeUrl, String? geoipUrl}) async {
    await _call('geo.update', {
      'geosite_url': geositeUrl ?? '',
      'geoip_url': geoipUrl ?? '',
      'target_dir': _geoDir,
    });
  }

  @override
  Future<VpnConflictReportDto> detectConflicts() async {
    final res = await _call('vpn.detect_conflicts') as Map<String, dynamic>;
    return VpnConflictReportDto.fromJson(res);
  }

  @override
  Future<void> resolveConflicts() async {
    await _call('vpn.resolve_conflicts');
  }

  @override
  Future<List<InstalledAppInfo>> getInstalledApps() async {
    if (Platform.isWindows) {
      final result = await Process.run('tasklist', ['/FO', 'CSV', '/NH']);
      if (result.exitCode != 0) return [];
      final seen = <String>{};
      final apps = <InstalledAppInfo>[];
      for (final line in LineSplitter.split(result.stdout.toString())) {
        final parts = line.split('","');
        if (parts.isEmpty) continue;
        final exe = parts[0].replaceAll('"', '').trim();
        if (exe.isEmpty || !exe.toLowerCase().endsWith('.exe')) continue;
        if (seen.add(exe.toLowerCase())) {
          apps.add(InstalledAppInfo(identifier: exe, name: exe));
        }
      }
      apps.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      return apps;
    }

    final result = await Process.run('ps', ['-eo', 'comm=']);
    if (result.exitCode != 0) return [];
    final seen = <String>{};
    final apps = <InstalledAppInfo>[];
    for (final line in LineSplitter.split(result.stdout.toString())) {
      final proc = p.basename(line.trim());
      if (proc.isEmpty) continue;
      if (seen.add(proc.toLowerCase())) {
        apps.add(InstalledAppInfo(identifier: proc, name: proc));
      }
    }
    apps.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return apps;
  }

  @override
  Future<void> dispose() async {
    try {
      if (_socket != null) {
        await _call('vpn.stop', null, const Duration(seconds: 3));
      }
    } catch (_) {}
    try {
      if (_socket != null) {
        await _call('core.shutdown', null, const Duration(seconds: 2));
      }
    } catch (_) {}
    await _sub?.cancel();
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
    final proc = _spawnedCore;
    _spawnedCore = null;
    if (proc != null) {
      try {
        await proc.exitCode.timeout(const Duration(seconds: 3));
      } catch (_) {
        proc.kill();
      }
    }
    await _stateCtrl.close();
    await _statsCtrl.close();
    await _logCtrl.close();
    await _progressCtrl.close();
    await _pingCtrl.close();
  }
}
