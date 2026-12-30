import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:frieren_vpn/app/providers.dart';
import 'package:frieren_vpn/core_bridge/dto/models.dart';
import 'package:frieren_vpn/core_bridge/stub_backend.dart';
import 'package:frieren_vpn/data/db/app_database.dart';

class _ConflictRaceBackend extends StubVpnBackend {
  final Future<void> Function()? onDetect;
  final Future<void> Function()? onResolve;
  Map<String, dynamic>? lastStartRequest;
  VpnStatusDto _status = const VpnStatusDto(state: VpnConnectionState.disconnected);

  _ConflictRaceBackend({this.onDetect, this.onResolve});

  @override
  Future<VpnStatusDto> getStatus() async => _status;

  @override
  Future<VpnConflictReportDto> detectConflicts() async {
    if (onDetect != null) {
      await onDetect!();
    }
    return const VpnConflictReportDto(
      hasConflict: true,
      processes: ['happ.exe'],
      summary: 'Процессы: happ.exe',
    );
  }

  @override
  Future<void> resolveConflicts() async {
    if (onResolve != null) {
      await onResolve!();
    }
  }

  @override
  Future<VpnStatusDto> start(Map<String, dynamic> startRequest) async {
    lastStartRequest = Map<String, dynamic>.from(startRequest);
    _status = VpnStatusDto(
      state: VpnConnectionState.connected,
      connectedAt: 1700000000,
      nodeId: (startRequest['node_id'] as num?)?.toInt(),
      serverName: startRequest['server_name'] as String?,
      tunnelMode: startRequest['tunnel_mode'] as String?,
    );
    return _status;
  }
}

Map<String, dynamic> _makeSubRes({
  required String title,
  required List<Map<String, dynamic>> nodes,
}) =>
    {
      'url': 'https://example.com/sub',
      'meta': {
        'title': title,
        'update_interval_hours': 24,
      },
      'nodes': nodes,
    };

Map<String, dynamic> _nodePayload(
  String name,
  String addr, {
  int port = 443,
  String uri = '',
}) =>
    {
      'name': name,
      'country_code': name.contains('Финляндия') ? 'FI' : 'US',
      'protocol': 'vless',
      'address': addr,
      'port': port,
      'raw_uri': uri.isNotEmpty ? uri : 'vless://uuid@$addr:$port#$name',
      'outbound_json': {
        'protocol': 'vless',
        'settings': {
          'vnext': [
            {'address': addr, 'port': port}
          ],
        },
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('frieren_test_db_');
    db = AppDatabase(p.join(tempDir.path, 'test.db'));
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('saveSubscriptionResult preserves server_nodes IDs and pings across refreshes',
      () async {
    final subId = await db.saveSubscriptionResult(_makeSubRes(
      title: 'Main Sub',
      nodes: [
        _nodePayload('🇺🇸 США #1 [Стандарт]', 'us1.example.com'),
        _nodePayload('🇫🇮 Финляндия #1 [Стандарт]', 'fi1.example.com'),
        _nodePayload('🇩🇪 Германия #1 [Стандарт]', 'de1.example.com'),
      ],
    ));

    final initialNodes = await db.getNodesForSubscription(subId);
    expect(initialNodes.length, 3);
    final fiInitial = initialNodes[1];
    await db.updateSingleNodePing(fiInitial.id, 42, 'proxy_get');
    await db.updateSettings({
      'active_node_id': fiInitial.id,
      'active_subscription_id': subId,
    });

    // Refresh with reordered list, Finland URI slightly updated, Germany removed, Japan added.
    await db.saveSubscriptionResult(
      _makeSubRes(
        title: 'Main Sub',
        nodes: [
          _nodePayload('🇯🇵 Япония #1 [Стандарт]', 'jp1.example.com'),
          _nodePayload(
            '🇫🇮 Финляндия #1 [Стандарт]',
            'fi1.example.com',
            uri: 'vless://new-uuid@fi1.example.com:443#FI',
          ),
          _nodePayload('🇺🇸 США #1 [Стандарт]', 'us1.example.com'),
        ],
      ),
      existingSubId: subId,
    );

    final updatedNodes = await db.getNodesForSubscription(subId);
    final fiAfter = updatedNodes.firstWhere((n) => n.address == 'fi1.example.com');
    final usAfter = updatedNodes.firstWhere((n) => n.address == 'us1.example.com');
    final settingsAfter = await db.getSettings();

    expect(fiAfter.id, fiInitial.id);
    expect(fiAfter.lastPingMs, 42);
    expect(usAfter.id, initialNodes[0].id);
    expect(settingsAfter.activeNodeId, fiInitial.id);
    expect(updatedNodes.any((n) => n.address == 'de1.example.com'), isFalse);
  });

  test('resolveActiveNode matches live serverName when live nodeId is stale', () {
    const nodes = [
      ServerNodeModel(
        id: 10,
        subscriptionId: 1,
        name: '🇺🇸 США #1 [Стандарт]',
        countryCode: 'US',
        protocol: 'vless',
        address: 'us1.example.com',
        port: 443,
        rawUri: 'vless://us',
        outboundJson: '{}',
      ),
      ServerNodeModel(
        id: 25,
        subscriptionId: 1,
        name: '🇫🇮 Финляндия #1 [Стандарт]',
        countryCode: 'FI',
        protocol: 'vless',
        address: 'fi1.example.com',
        port: 443,
        rawUri: 'vless://fi',
        outboundJson: '{}',
      ),
    ];

    const status = VpnStatusDto(
      state: VpnConnectionState.connected,
      nodeId: 5, // stale pre-refresh ID
      serverName: 'Финляндия #1 [Стандарт]',
    );
    const settings = AppSettingsModel(
      hwid: 'hwid',
      activeSubscriptionId: 1,
      activeNodeId: 5,
    );

    final resolved = resolveActiveNode(
      nodes: nodes,
      status: status,
      settings: settings,
    );
    expect(resolved?.id, 25);
    expect(resolved?.address, 'fi1.example.com');
  });

  test('connectSelected re-resolves Finland if subscription refreshes mid-conflict',
      () async {
    final subId = await db.saveSubscriptionResult(_makeSubRes(
      title: 'Main Sub',
      nodes: [
        _nodePayload('🇺🇸 США #1 [Стандарт]', 'us1.example.com'),
        _nodePayload('🇫🇮 Финляндия #1 [Стандарт]', 'fi1.example.com'),
      ],
    ));
    final initialNodes = await db.getNodesForSubscription(subId);
    final fiInitial = initialNodes[1];
    await db.updateSettings({
      'active_node_id': fiInitial.id,
      'active_subscription_id': subId,
    });

    // Simulate an external deletion + reinsertion (worst-case ID churn) during conflict check.
    late _ConflictRaceBackend backend;
    backend = _ConflictRaceBackend(
      onDetect: () async {
        final rawDb = await db.db;
        await rawDb.transaction((txn) async {
          await txn.delete('server_nodes', where: 'subscription_id = ?', whereArgs: [subId]);
          await txn.insert('server_nodes', {
            'subscription_id': subId,
            'name': '🇺🇸 США #1 [Стандарт]',
            'country_code': 'US',
            'protocol': 'vless',
            'address': 'us1.example.com',
            'port': 443,
            'raw_uri': 'vless://uuid@us1.example.com:443#US',
            'outbound_json': '{"protocol":"vless"}',
            'sort_order': 0,
          });
          await txn.insert('server_nodes', {
            'subscription_id': subId,
            'name': '🇫🇮 Финляндия #1 [Стандарт]',
            'country_code': 'FI',
            'protocol': 'vless',
            'address': 'fi1.example.com',
            'port': 443,
            'raw_uri': 'vless://uuid@fi1.example.com:443#FI',
            'outbound_json': '{"protocol":"vless"}',
            'sort_order': 1,
          });
        });
      },
    );

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        backendProvider.overrideWithValue(backend),
      ],
    );
    addTearDown(container.dispose);

    await container.read(settingsProvider.notifier).load();
    await container.read(vpnControllerProvider).connectSelected();

    final nodesAfter = await db.getNodesForSubscription(subId);
    final fiNew = nodesAfter[1];
    expect(fiNew.id, isNot(fiInitial.id));
    expect(backend.lastStartRequest?['node_id'], fiNew.id);
    expect(backend.lastStartRequest?['server_name'], 'Финляндия #1 [Стандарт]');
    expect(
      container.read(settingsProvider).valueOrNull?.activeNodeId,
      fiNew.id,
    );
    expect((await db.getSettings()).activeNodeId, fiNew.id);
  });

  testWidgets(
      'conflict dialog resolve + background refresh keeps Finland selected instead of USA',
      (tester) async {
    late int subId;
    late ServerNodeModel fiInitial;
    await tester.runAsync(() async {
      subId = await db.saveSubscriptionResult(_makeSubRes(
        title: 'Main Sub',
        nodes: [
          _nodePayload('🇺🇸 США #1 [Стандарт]', 'us1.example.com'),
          _nodePayload('🇫🇮 Финляндия #1 [Стандарт]', 'fi1.example.com'),
        ],
      ));
      final initialNodes = await db.getNodesForSubscription(subId);
      fiInitial = initialNodes[1];
      await db.updateSettings({
        'active_node_id': fiInitial.id,
        'active_subscription_id': subId,
      });
    });

    final backend = _ConflictRaceBackend(
      onResolve: () async {
        // Simulate background refresh completing during/after conflict resolution.
        await db.saveSubscriptionResult(
          _makeSubRes(
            title: 'Main Sub',
            nodes: [
              _nodePayload('🇺🇸 США #1 [Стандарт]', 'us1.example.com'),
              _nodePayload('🇫🇮 Финляндия #1 [Стандарт]', 'fi1.example.com'),
            ],
          ),
          existingSubId: subId,
        );
      },
    );

    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          backendProvider.overrideWithValue(backend),
        ],
        child: MaterialApp(
          navigatorKey: appNavigatorKey,
          home: Scaffold(
            body: Consumer(
              builder: (_, ref, __) {
                capturedRef = ref;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => capturedRef.read(settingsProvider.notifier).load());

    late Future<void> connectFut;
    await tester.runAsync(() async {
      connectFut = capturedRef.read(vpnControllerProvider).connectSelected();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    expect(find.text('Обнаружен другой активный VPN'), findsOneWidget);
    await tester.tap(find.text('Выключить и подключить'));
    await tester.pump();
    await tester.runAsync(() => connectFut);
    capturedRef.read(processBannerProvider.notifier).dismiss();
    await tester.pump();

    expect(backend.lastStartRequest?['node_id'], fiInitial.id);
    expect(backend.lastStartRequest?['server_name'], 'Финляндия #1 [Стандарт]');
    expect(
      capturedRef.read(settingsProvider).valueOrNull?.activeNodeId,
      fiInitial.id,
    );
  });
}
