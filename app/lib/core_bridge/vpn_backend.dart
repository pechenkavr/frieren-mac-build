import 'dart:io';

import 'android_backend.dart';
import 'dto/models.dart';
import 'stub_backend.dart';
import 'windows_backend.dart';

/// Unified platform contract between Flutter UI and the Go Xray core.
abstract class VpnBackend {
  Future<void> init();

  Future<VpnStatusDto> start(Map<String, dynamic> startRequest);
  Future<VpnStatusDto> stop();
  Future<VpnStatusDto> restart(Map<String, dynamic> startRequest);
  Future<VpnStatusDto> getStatus();

  Stream<VpnStatusDto> watchState();
  Stream<TrafficStatsDto> watchStats();
  Stream<LogEntryDto> watchLogs();
  Stream<DownloadProgressDto> watchDownloadProgress();
  Stream<PingResultDto> watchPingResults();
  Future<List<LogEntryDto>> recentLogs();

  Future<CoreVersionDto> getCoreVersion();
  Future<GeoStatusDto> getGeoStatus({String? geositeUrl, String? geoipUrl});
  Future<void> reconnectCore() async {}

  Future<Map<String, dynamic>> parseInput(String rawInput, String localHWID);
  Future<Map<String, dynamic>> fetchSubscription({
    required String url,
    required bool sendHwid,
    required Map<String, String> headers,
  });
  Future<Map<int, int>> pingBatch({
    required String pingType,
    required String testUrl,
    required List<ServerNodeModel> nodes,
    bool allowInsecure = false,
  });
  Future<void> updateGeoFiles({String? geositeUrl, String? geoipUrl});

  Future<VpnConflictReportDto> detectConflicts();
  Future<void> resolveConflicts();

  Future<List<InstalledAppInfo>> getInstalledApps();
  Future<void> dispose();

  factory VpnBackend.create() {
    if (Platform.isAndroid) {
      return AndroidVpnBackend();
    }
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      return WindowsVpnBackend();
    }
    return StubVpnBackend();
  }
}
