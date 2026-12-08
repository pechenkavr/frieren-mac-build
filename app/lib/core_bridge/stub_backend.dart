import 'dart:async';

import 'dto/models.dart';
import 'vpn_backend.dart';

/// Placeholder backend for future iOS / macOS / Linux implementations.
class StubVpnBackend implements VpnBackend {
  final _stateCtrl = StreamController<VpnStatusDto>.broadcast();
  final _statsCtrl = StreamController<TrafficStatsDto>.broadcast();
  final _logCtrl = StreamController<LogEntryDto>.broadcast();
  final _progressCtrl = StreamController<DownloadProgressDto>.broadcast();
  final _pingCtrl = StreamController<PingResultDto>.broadcast();

  @override
  Future<void> init() async {}

  @override
  Future<VpnStatusDto> start(Map<String, dynamic> startRequest) async {
    const err = VpnStatusDto(
      state: VpnConnectionState.error,
      errorCode: 'UNSUPPORTED_OS',
      errorMessage: 'Эта платформа будет поддержана в следующем этапе (iOS/macOS/Linux).',
    );
    _stateCtrl.add(err);
    return err;
  }

  @override
  Future<VpnStatusDto> stop() async =>
      const VpnStatusDto(state: VpnConnectionState.disconnected);

  @override
  Future<VpnStatusDto> restart(Map<String, dynamic> startRequest) =>
      start(startRequest);

  @override
  Future<VpnStatusDto> getStatus() async =>
      const VpnStatusDto(state: VpnConnectionState.disconnected);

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
  Future<CoreVersionDto> getCoreVersion() async => const CoreVersionDto();

  @override
  Future<GeoStatusDto> getGeoStatus({String? geositeUrl, String? geoipUrl}) async =>
      const GeoStatusDto();

  @override
  Future<void> reconnectCore() async {}

  @override
  Future<List<LogEntryDto>> recentLogs() async => [];

  @override
  Future<Map<String, dynamic>> parseInput(String rawInput, String localHWID) async =>
      {'type': 'error', 'error_message': 'Платформа пока не подключена'};

  @override
  Future<Map<String, dynamic>> fetchSubscription({
    required String url,
    required bool sendHwid,
    required Map<String, String> headers,
  }) async =>
      throw UnsupportedError('Platform backend not implemented yet');

  @override
  Future<Map<int, int>> pingBatch({
    required String pingType,
    required String testUrl,
    required List<ServerNodeModel> nodes,
    bool allowInsecure = false,
  }) async =>
      {};

  @override
  Future<void> updateGeoFiles({String? geositeUrl, String? geoipUrl}) async {}

  @override
  Future<VpnConflictReportDto> detectConflicts() async =>
      const VpnConflictReportDto();

  @override
  Future<void> resolveConflicts() async {}

  @override
  Future<List<InstalledAppInfo>> getInstalledApps() async => [];

  @override
  Future<void> dispose() async {
    await _stateCtrl.close();
    await _statsCtrl.close();
    await _logCtrl.close();
    await _progressCtrl.close();
    await _pingCtrl.close();
  }
}
