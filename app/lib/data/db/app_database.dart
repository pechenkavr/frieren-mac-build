import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqf;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core_bridge/dto/models.dart';

class AppDatabase {
  final String? dbPathOverride;
  sqf.Database? _db;

  AppDatabase([this.dbPathOverride]);

  Future<sqf.Database> get db async {
    if (_db != null) return _db!;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      sqf.databaseFactory = databaseFactoryFfi;
    }
    final String dbPath;
    if (dbPathOverride != null) {
      dbPath = dbPathOverride!;
    } else {
      final dir = await getApplicationSupportDirectory();
      dbPath = p.join(dir.path, 'frieren_vpn.db');
    }
    _db = await sqf.openDatabase(
      dbPath,
      version: 4,
      onConfigure: (database) async {
        await database.execute('PRAGMA foreign_keys = ON;');
      },
      onCreate: (database, version) async {
        await _createSchema(database);
        await _seedDefaults(database);
      },
      onUpgrade: (database, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await database.execute(
              "ALTER TABLE routing_profiles ADD COLUMN geoip_url TEXT NOT NULL DEFAULT '';");
          await database.execute(
              "ALTER TABLE routing_profiles ADD COLUMN geosite_url TEXT NOT NULL DEFAULT '';");
        }
        if (oldVersion < 3) {
          // Avoid 198.18.0.0/15 FakeDNS IP cache poisoning timeouts across server switches.
          await database.execute('UPDATE app_settings SET fake_dns_enabled = 0;');
        }
        if (oldVersion < 4) {
          await database.execute(
              "ALTER TABLE routing_profiles ADD COLUMN domestic_dns_domain TEXT NOT NULL DEFAULT '';");
        }
      },
    );
    return _db!;
  }

  Future<void> _createSchema(sqf.Database d) async {
    await d.execute('''
      CREATE TABLE IF NOT EXISTS subscriptions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        url TEXT NULL,
        traffic_used INTEGER NOT NULL DEFAULT 0,
        traffic_total INTEGER NOT NULL DEFAULT 0,
        expires_at INTEGER NULL,
        update_interval_hours INTEGER NOT NULL DEFAULT 24,
        support_url TEXT NULL,
        web_page_url TEXT NULL,
        announce_text TEXT NULL,
        provider_id TEXT NULL,
        custom_user_agent TEXT NULL,
        hide_settings INTEGER NOT NULL DEFAULT 0,
        always_hwid INTEGER NOT NULL DEFAULT 0,
        auto_update_on_open INTEGER NOT NULL DEFAULT 0,
        ping_on_open INTEGER NOT NULL DEFAULT 0,
        notify_before_expire INTEGER NOT NULL DEFAULT 0,
        is_json_restricted INTEGER NOT NULL DEFAULT 0,
        is_frieren_native INTEGER NOT NULL DEFAULT 0,
        full_xray_json TEXT NULL,
        last_updated_at INTEGER NULL,
        last_error TEXT NULL,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      );
    ''');

    await d.execute('''
      CREATE TABLE IF NOT EXISTS server_nodes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        subscription_id INTEGER NOT NULL REFERENCES subscriptions(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        country_code TEXT NULL,
        protocol TEXT NOT NULL,
        address TEXT NOT NULL,
        port INTEGER NOT NULL,
        raw_uri TEXT NOT NULL,
        outbound_json TEXT NOT NULL,
        last_ping_ms INTEGER NULL,
        last_ping_type TEXT NULL,
        last_ping_at INTEGER NULL,
        sort_order INTEGER NOT NULL DEFAULT 0
      );
    ''');

    await d.execute('''
      CREATE TABLE IF NOT EXISTS routing_profiles (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        subscription_id INTEGER NULL REFERENCES subscriptions(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 0,
        is_locked INTEGER NOT NULL DEFAULT 0,
        global_proxy INTEGER NOT NULL DEFAULT 1,
        route_order TEXT NOT NULL DEFAULT 'block-proxy-direct',
        domain_strategy TEXT NOT NULL DEFAULT 'IPIfNonMatch',
        remote_dns_type TEXT NOT NULL DEFAULT 'DoH',
        remote_dns_domain TEXT NOT NULL DEFAULT 'https://cloudflare-dns.com/dns-query',
        remote_dns_ip TEXT NOT NULL DEFAULT '1.1.1.1',
        domestic_dns_type TEXT NOT NULL DEFAULT 'DoU',
        domestic_dns_domain TEXT NOT NULL DEFAULT '',
        domestic_dns_ip TEXT NOT NULL DEFAULT '77.88.8.8',
        dns_hosts_json TEXT NOT NULL DEFAULT '{}',
        geoip_url TEXT NOT NULL DEFAULT '',
        geosite_url TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      );
    ''');

    await d.execute('''
      CREATE TABLE IF NOT EXISTS routing_rules (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        profile_id INTEGER NOT NULL REFERENCES routing_profiles(id) ON DELETE CASCADE,
        rule_type TEXT NOT NULL,
        value TEXT NOT NULL,
        action TEXT NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1,
        sort_order INTEGER NOT NULL DEFAULT 0
      );
    ''');

    await d.execute('''
      CREATE TABLE IF NOT EXISTS app_split_rules (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        subscription_id INTEGER NULL REFERENCES subscriptions(id) ON DELETE CASCADE,
        platform TEXT NOT NULL,
        mode TEXT NOT NULL,
        app_identifier TEXT NOT NULL,
        app_name TEXT NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1
      );
    ''');

    await d.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        active_subscription_id INTEGER NULL,
        active_node_id INTEGER NULL,
        tunnel_mode TEXT NOT NULL DEFAULT 'tun',
        per_app_mode TEXT NOT NULL DEFAULT 'off',
        ping_type TEXT NOT NULL DEFAULT 'proxy_get',
        ping_display TEXT NOT NULL DEFAULT 'ms',
        ping_test_url TEXT NOT NULL DEFAULT 'https://cp.cloudflare.com/generate_204',
        ping_on_launch INTEGER NOT NULL DEFAULT 0,
        auto_select_fastest INTEGER NOT NULL DEFAULT 0,
        fragment_enabled INTEGER NOT NULL DEFAULT 0,
        fragment_packets TEXT NOT NULL DEFAULT 'tlshello',
        fragment_length TEXT NOT NULL DEFAULT '10-20',
        fragment_interval TEXT NOT NULL DEFAULT '10-20',
        mux_enabled INTEGER NOT NULL DEFAULT 0,
        mux_concurrency INTEGER NOT NULL DEFAULT 8,
        fake_dns_enabled INTEGER NOT NULL DEFAULT 0,
        sniffing_enabled INTEGER NOT NULL DEFAULT 1,
        allow_insecure INTEGER NOT NULL DEFAULT 0,
        ipv6_mode TEXT NOT NULL DEFAULT 'prefer_v4',
        socks_port INTEGER NOT NULL DEFAULT 10808,
        http_port INTEGER NOT NULL DEFAULT 10809,
        lan_sharing INTEGER NOT NULL DEFAULT 0,
        auto_connect_on_boot INTEGER NOT NULL DEFAULT 0,
        send_hwid_default INTEGER NOT NULL DEFAULT 1,
        intercept_happ_links INTEGER NOT NULL DEFAULT 1,
        hwid TEXT NOT NULL,
        theme_mode TEXT NOT NULL DEFAULT 'system',
        locale TEXT NOT NULL DEFAULT 'ru'
      );
    ''');

    await d.execute('''
      CREATE TABLE IF NOT EXISTS promo_cache (
        placement TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        fetched_at INTEGER NOT NULL,
        expires_at INTEGER NOT NULL
      );
    ''');
  }

  Future<void> _seedDefaults(sqf.Database d) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final hwid = _generateDeviceHwid();

    await d.insert('app_settings', {
      'id': 1,
      'hwid': hwid,
      'theme_mode': 'system',
      'tunnel_mode': 'tun',
    });

    // Preset 1: Smart RU Direct (Default Active)
    final ruId = await d.insert('routing_profiles', {
      'name': 'Умный обход (РФ напрямую)',
      'is_active': 1,
      'global_proxy': 1,
      'created_at': now,
    });
    await d.insert('routing_rules', {
      'profile_id': ruId,
      'rule_type': 'geosite',
      'value': 'category-ru',
      'action': 'direct',
      'sort_order': 1,
    });
    await d.insert('routing_rules', {
      'profile_id': ruId,
      'rule_type': 'geoip',
      'value': 'ru',
      'action': 'direct',
      'sort_order': 2,
    });
    await d.insert('routing_rules', {
      'profile_id': ruId,
      'rule_type': 'geosite',
      'value': 'category-ads-all',
      'action': 'block',
      'sort_order': 3,
    });

    // Preset 2: Global Proxy (All traffic through VPN)
    await d.insert('routing_profiles', {
      'name': 'Весь трафик (Global)',
      'is_active': 0,
      'global_proxy': 1,
      'created_at': now,
    });
  }

  String _generateDeviceHwid() {
    final rand = Random.secure();
    final seed =
        '${Platform.operatingSystem}:${Platform.localHostname}:${DateTime.now().microsecondsSinceEpoch}:${rand.nextInt(1 << 30)}';
    return sha256.convert(utf8.encode(seed)).toString().substring(0, 24);
  }

  // --- Queries & Mutations ---

  Future<AppSettingsModel> getSettings() async {
    final d = await db;
    final rows = await d.query('app_settings', where: 'id = 1');
    return AppSettingsModel.fromRow(rows.first);
  }

  Future<void> updateSettings(Map<String, Object?> values) async {
    final d = await db;
    await d.update('app_settings', values, where: 'id = 1');
  }

  Future<List<SubscriptionModel>> getSubscriptions() async {
    final d = await db;
    final rows = await d.query('subscriptions', orderBy: 'sort_order ASC, id DESC');
    return rows.map(SubscriptionModel.fromRow).toList();
  }

  Future<SubscriptionModel?> getSubscriptionById(int id) async {
    final d = await db;
    final rows = await d.query('subscriptions', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return SubscriptionModel.fromRow(rows.first);
  }

  Future<List<ServerNodeModel>> getNodesForSubscription(int subId) async {
    final d = await db;
    final rows = await d.query(
      'server_nodes',
      where: 'subscription_id = ?',
      whereArgs: [subId],
      orderBy: 'sort_order ASC, id ASC',
    );
    return rows.map(ServerNodeModel.fromRow).toList();
  }

  Future<List<ServerNodeModel>> getAllNodes() async {
    final d = await db;
    final rows = await d.query(
      'server_nodes',
      orderBy: 'subscription_id ASC, sort_order ASC, id ASC',
    );
    return rows.map(ServerNodeModel.fromRow).toList();
  }

  Future<ServerNodeModel?> getNodeById(int id) async {
    final d = await db;
    final rows = await d.query('server_nodes', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return ServerNodeModel.fromRow(rows.first);
  }

  Future<int> saveSubscriptionResult(
    Map<String, dynamic> subRes, {
    int? existingSubId,
    int? activeNodeIdHint,
    String? activeServerNameHint,
  }) async {
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final meta = subRes['meta'] as Map<String, dynamic>? ?? {};
    final userinfo = meta['userinfo'] as Map<String, dynamic>?;
    final nodes = subRes['nodes'] as List<dynamic>? ?? [];
    final routing = subRes['routing_profile'] as Map<String, dynamic>?;

    final upload = (userinfo?['upload'] as num?)?.toInt() ?? 0;
    final download = (userinfo?['download'] as num?)?.toInt() ?? 0;

    final subValues = <String, Object?>{
      'title': meta['title'] ?? 'Подписка',
      'url': subRes['url'],
      'traffic_used': upload + download,
      'traffic_total': (userinfo?['total'] as num?)?.toInt() ?? 0,
      'expires_at': (userinfo?['expire'] as num?)?.toInt(),
      'update_interval_hours': (meta['update_interval_hours'] as num?)?.toInt() ?? 24,
      'support_url': meta['support_url'],
      'web_page_url': meta['web_page_url'],
      'announce_text': meta['announce'],
      'provider_id': meta['provider_id'],
      'custom_user_agent': meta['custom_user_agent'],
      'hide_settings': (meta['hide_settings'] == true) ? 1 : 0,
      'always_hwid': (meta['always_hwid'] == true) ? 1 : 0,
      'auto_update_on_open': (meta['auto_update_on_open'] == true) ? 1 : 0,
      'ping_on_open': (meta['ping_on_open'] == true) ? 1 : 0,
      'notify_before_expire': (meta['notify_before_expire'] == true) ? 1 : 0,
      'is_json_restricted': (meta['is_json_restricted'] == true) ? 1 : 0,
      'is_frieren_native': (meta['is_frieren_native'] == true) ? 1 : 0,
      'full_xray_json': subRes['full_xray_json'] != null
          ? jsonEncode(subRes['full_xray_json'])
          : null,
      'last_updated_at': now,
      'last_error': null,
    };

    return d.transaction((txn) async {
      int subId;
      Map<String, Object?>? prevActiveNode;
      int? prevActiveNodeId;
      int? prevActiveSubId;
      List<Map<String, Object?>> oldNodes = const [];
      final pingByUri = <String, Map<String, Object?>>{};
      final pingByKey = <String, Map<String, Object?>>{};

      if (existingSubId != null) {
        subId = existingSubId;
        final settingsRows = await txn.query(
          'app_settings',
          columns: ['active_node_id', 'active_subscription_id'],
          where: 'id = 1',
          limit: 1,
        );
        prevActiveNodeId = settingsRows.isNotEmpty
            ? settingsRows.first['active_node_id'] as int?
            : null;
        prevActiveSubId = settingsRows.isNotEmpty
            ? settingsRows.first['active_subscription_id'] as int?
            : null;

        oldNodes = await txn.query(
          'server_nodes',
          where: 'subscription_id = ?',
          whereArgs: [subId],
          orderBy: 'sort_order ASC, id ASC',
        );
        for (final row in oldNodes) {
          final rid = row['id'] as int?;
          if (activeNodeIdHint != null && activeNodeIdHint > 0 && rid == activeNodeIdHint) {
            prevActiveNode = row;
          } else if (prevActiveNode == null && prevActiveNodeId != null && rid == prevActiveNodeId) {
            prevActiveNode = row;
          }
          final pingMs = row['last_ping_ms'] as int?;
          if (pingMs != null) {
            final pingData = {
              'last_ping_ms': pingMs,
              'last_ping_type': row['last_ping_type'],
              'last_ping_at': row['last_ping_at'],
            };
            final rawUri = (row['raw_uri'] as String? ?? '').trim();
            if (rawUri.isNotEmpty) {
              pingByUri[rawUri] = pingData;
            }
            final key =
                '${row['protocol']}|${row['address']}|${row['port']}|${row['name']}';
            pingByKey[key] = pingData;
          }
        }
        if (prevActiveNode == null &&
            activeServerNameHint != null &&
            activeServerNameHint.trim().isNotEmpty &&
            (prevActiveSubId == subId || activeNodeIdHint != null)) {
          final normHint = _normalizeServerName(activeServerNameHint);
          for (final row in oldNodes) {
            final rowName = row['name'] as String? ?? '';
            if (rowName.trim() == activeServerNameHint.trim() ||
                _normalizeServerName(rowName) == normHint) {
              prevActiveNode = row;
              break;
            }
          }
        }

        await txn.update('subscriptions', subValues, where: 'id = ?', whereArgs: [subId]);
      } else {
        subValues['created_at'] = now;
        subId = await txn.insert('subscriptions', subValues);
      }

      // Match incoming nodes 1-to-1 with existing rows so server_nodes.id values
      // stay stable across refreshes (preserving active_node_id and live VPN node_id).
      final matchedOldForNew = List<Map<String, Object?>?>.filled(nodes.length, null);
      final usedOldIds = <int>{};
      if (oldNodes.isNotEmpty && nodes.isNotEmpty) {
        for (var pass = 0; pass < 4; pass++) {
          for (var i = 0; i < nodes.length; i++) {
            if (matchedOldForNew[i] != null) continue;
            final n = nodes[i] as Map<String, dynamic>;
            final name = (n['name'] as String?) ?? 'Node ${i + 1}';
            final protocol = (n['protocol'] as String?) ?? 'vless';
            final address = (n['address'] as String?) ?? '';
            final port = (n['port'] as num?)?.toInt() ?? 443;
            final rawUri = ((n['raw_uri'] as String?) ?? '').trim();

            for (final oldRow in oldNodes) {
              final oldId = oldRow['id'] as int;
              if (usedOldIds.contains(oldId)) continue;
              final oldUri = (oldRow['raw_uri'] as String? ?? '').trim();
              final oldName = oldRow['name'] as String? ?? '';
              final oldProto = oldRow['protocol'] as String? ?? '';
              final oldAddr = oldRow['address'] as String? ?? '';
              final oldPort = oldRow['port'] as int? ?? 0;

              final bool matches;
              switch (pass) {
                case 0:
                  matches = rawUri.isNotEmpty && oldUri == rawUri;
                  break;
                case 1:
                  matches = oldName == name &&
                      oldProto == protocol &&
                      oldAddr == address &&
                      oldPort == port;
                  break;
                case 2:
                  matches = oldProto == protocol &&
                      oldAddr == address &&
                      oldPort == port;
                  break;
                default:
                  matches = oldName == name;
                  break;
              }
              if (matches) {
                matchedOldForNew[i] = oldRow;
                usedOldIds.add(oldId);
                break;
              }
            }
          }
        }
      }

      final upsertedNodes = <Map<String, Object?>>[];
      for (var i = 0; i < nodes.length; i++) {
        final n = nodes[i] as Map<String, dynamic>;
        final name = (n['name'] as String?) ?? 'Node ${i + 1}';
        final protocol = (n['protocol'] as String?) ?? 'vless';
        final address = (n['address'] as String?) ?? '';
        final port = (n['port'] as num?)?.toInt() ?? 443;
        final rawUri = (n['raw_uri'] as String?) ?? '';
        final matchedOld = matchedOldForNew[i];

        final int effectiveId;
        if (matchedOld != null) {
          effectiveId = matchedOld['id'] as int;
          await txn.update(
            'server_nodes',
            {
              'name': name,
              'country_code': n['country_code'],
              'protocol': protocol,
              'address': address,
              'port': port,
              'raw_uri': rawUri,
              'outbound_json': jsonEncode(n['outbound_json']),
              'sort_order': i,
            },
            where: 'id = ?',
            whereArgs: [effectiveId],
          );
        } else {
          final key = '$protocol|$address|$port|$name';
          final prevPing = (rawUri.trim().isNotEmpty ? pingByUri[rawUri.trim()] : null) ??
              pingByKey[key];
          final rowMap = <String, Object?>{
            'subscription_id': subId,
            'name': name,
            'country_code': n['country_code'],
            'protocol': protocol,
            'address': address,
            'port': port,
            'raw_uri': rawUri,
            'outbound_json': jsonEncode(n['outbound_json']),
            'last_ping_ms': prevPing?['last_ping_ms'],
            'last_ping_type': prevPing?['last_ping_type'],
            'last_ping_at': prevPing?['last_ping_at'],
            'sort_order': i,
          };
          effectiveId = await txn.insert('server_nodes', rowMap);
        }

        upsertedNodes.add({
          'id': effectiveId,
          'name': name,
          'protocol': protocol,
          'address': address,
          'port': port,
          'raw_uri': rawUri,
        });
      }

      final removedIds = <int>{};
      for (final oldRow in oldNodes) {
        final oldId = oldRow['id'] as int;
        if (!usedOldIds.contains(oldId)) {
          removedIds.add(oldId);
          await txn.delete('server_nodes', where: 'id = ?', whereArgs: [oldId]);
        }
      }

      if (prevActiveNode != null && upsertedNodes.isNotEmpty) {
        final oldActiveId = prevActiveNode['id'] as int;
        int? matchedNewId;
        if (usedOldIds.contains(oldActiveId)) {
          matchedNewId = oldActiveId;
        } else {
          final oldUri = (prevActiveNode['raw_uri'] as String? ?? '').trim();
          final oldName = prevActiveNode['name'] as String? ?? '';
          final oldProto = prevActiveNode['protocol'] as String? ?? '';
          final oldAddr = prevActiveNode['address'] as String? ?? '';
          final oldPort = prevActiveNode['port'] as int? ?? 0;

          if (oldUri.isNotEmpty) {
            for (final item in upsertedNodes) {
              if ((item['raw_uri'] as String? ?? '').trim() == oldUri) {
                matchedNewId = item['id'] as int;
                break;
              }
            }
          }
          matchedNewId ??= upsertedNodes
              .cast<Map<String, Object?>?>()
              .firstWhere(
                (item) =>
                    item!['name'] == oldName &&
                    item['protocol'] == oldProto &&
                    item['address'] == oldAddr &&
                    item['port'] == oldPort,
                orElse: () => null,
              )?['id'] as int?;
          matchedNewId ??= upsertedNodes
              .cast<Map<String, Object?>?>()
              .firstWhere(
                (item) =>
                    item!['protocol'] == oldProto &&
                    item['address'] == oldAddr &&
                    item['port'] == oldPort,
                orElse: () => null,
              )?['id'] as int?;
          matchedNewId ??= upsertedNodes
              .cast<Map<String, Object?>?>()
              .firstWhere(
                (item) => item!['name'] == oldName,
                orElse: () => null,
              )?['id'] as int?;
        }

        if (matchedNewId != null) {
          if (matchedNewId != prevActiveNodeId || prevActiveSubId != subId) {
            await txn.update(
              'app_settings',
              {
                'active_node_id': matchedNewId,
                'active_subscription_id': subId,
              },
              where: 'id = 1',
            );
          }
        } else if (prevActiveNodeId != null && removedIds.contains(prevActiveNodeId)) {
          await txn.update(
            'app_settings',
            {'active_node_id': null},
            where: 'id = 1',
          );
        }
      } else if (prevActiveNodeId != null && removedIds.contains(prevActiveNodeId)) {
        await txn.update(
          'app_settings',
          {'active_node_id': null},
          where: 'id = 1',
        );
      }

      if (routing != null) {
        await txn.delete('routing_profiles', where: 'subscription_id = ?', whereArgs: [subId]);
        await _insertHappRoutingProfile(txn, routing,
            subscriptionId: subId,
            isLocked: meta['is_json_restricted'] == true,
            autoActivate: true);
      } else if (existingSubId != null) {
        // Remove stale subscription-scoped routing when header is removed or Routing-Enable: 0.
        await txn.delete('routing_profiles', where: 'subscription_id = ?', whereArgs: [subId]);
      }

      return subId;
    });
  }

  Future<int> saveManualNodes(List<dynamic> nodes) async {
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return d.transaction((txn) async {
      final existing = await txn.query('subscriptions', where: 'url IS NULL', limit: 1);
      int subId;
      if (existing.isEmpty) {
        subId = await txn.insert('subscriptions', {
          'title': 'Локальные серверы',
          'url': null,
          'created_at': now,
          'sort_order': 999,
        });
      } else {
        subId = existing.first['id'] as int;
      }

      for (var i = 0; i < nodes.length; i++) {
        final n = nodes[i] as Map<String, dynamic>;
        await txn.insert('server_nodes', {
          'subscription_id': subId,
          'name': n['name'] ?? 'Manual Node',
          'country_code': n['country_code'],
          'protocol': n['protocol'] ?? 'vless',
          'address': n['address'] ?? '',
          'port': (n['port'] as num?)?.toInt() ?? 443,
          'raw_uri': n['raw_uri'] ?? '',
          'outbound_json': jsonEncode(n['outbound_json']),
          'sort_order': i,
        });
      }
      return subId;
    });
  }

  Future<void> deleteSubscription(int subId) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.rawUpdate(
        '''
        UPDATE app_settings
        SET active_node_id = CASE
              WHEN active_node_id IN (SELECT id FROM server_nodes WHERE subscription_id = ?) THEN NULL
              ELSE active_node_id
            END,
            active_subscription_id = CASE
              WHEN active_subscription_id = ? THEN NULL
              ELSE active_subscription_id
            END
        WHERE id = 1
        ''',
        [subId, subId],
      );
      await txn.delete('subscriptions', where: 'id = ?', whereArgs: [subId]);
    });
  }

  Future<void> updateSingleNodePing(int nodeId, int pingMs, String pingType) async {
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await d.update(
      'server_nodes',
      {
        'last_ping_ms': pingMs,
        'last_ping_type': pingType,
        'last_ping_at': now,
      },
      where: 'id = ?',
      whereArgs: [nodeId],
    );
  }

  Future<void> updateNodePings(Map<int, int> results, String pingType) async {
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await d.transaction((txn) async {
      for (final entry in results.entries) {
        await txn.update(
          'server_nodes',
          {
            'last_ping_ms': entry.value,
            'last_ping_type': pingType,
            'last_ping_at': now,
          },
          where: 'id = ?',
          whereArgs: [entry.key],
        );
      }
    });
  }

  Future<List<RoutingProfileModel>> getRoutingProfiles({int? subscriptionId}) async {
    final d = await db;
    if (subscriptionId != null) {
      final subRows = await d.query(
        'routing_profiles',
        where: 'subscription_id = ?',
        whereArgs: [subscriptionId],
      );
      if (subRows.isNotEmpty) {
        return subRows.map(RoutingProfileModel.fromRow).toList();
      }
    }
    final rows = await d.query(
      'routing_profiles',
      where: 'subscription_id IS NULL',
      orderBy: 'id ASC',
    );
    return rows.map(RoutingProfileModel.fromRow).toList();
  }

  Future<RoutingProfileModel> getActiveRoutingProfile({int? subscriptionId}) async {
    final profiles = await getRoutingProfiles(subscriptionId: subscriptionId);
    return profiles.firstWhere((p) => p.isActive, orElse: () => profiles.first);
  }

  Future<void> setActiveRoutingProfile(int profileId, {int? subscriptionId}) async {
    final d = await db;
    await d.transaction((txn) async {
      if (subscriptionId != null) {
        await txn.update('routing_profiles', {'is_active': 0},
            where: 'subscription_id = ?', whereArgs: [subscriptionId]);
      } else {
        await txn.update('routing_profiles', {'is_active': 0},
            where: 'subscription_id IS NULL');
      }
      await txn.update('routing_profiles', {'is_active': 1},
          where: 'id = ?', whereArgs: [profileId]);
    });
  }

  Future<List<RoutingRuleModel>> getRulesForProfile(int profileId) async {
    final d = await db;
    final rows = await d.query(
      'routing_rules',
      where: 'profile_id = ?',
      whereArgs: [profileId],
      orderBy: 'sort_order ASC, id ASC',
    );
    return rows.map(RoutingRuleModel.fromRow).toList();
  }

  Future<void> addRoutingRule(int profileId, String ruleType, String value, String action) async {
    final d = await db;
    await d.insert('routing_rules', {
      'profile_id': profileId,
      'rule_type': ruleType,
      'value': value.trim(),
      'action': action,
      'enabled': 1,
    });
  }

  Future<void> deleteRoutingRule(int ruleId) async {
    final d = await db;
    await d.delete('routing_rules', where: 'id = ?', whereArgs: [ruleId]);
  }

  Future<int> importHappRoutingProfile(
    Map<String, dynamic> rp, {
    bool autoActivate = true,
  }) async {
    final d = await db;
    return d.transaction((txn) async {
      if (autoActivate) {
        await txn.update('routing_profiles', {'is_active': 0},
            where: 'subscription_id IS NULL');
      }
      return _insertHappRoutingProfile(txn, rp, autoActivate: autoActivate);
    });
  }

  Future<int> _insertHappRoutingProfile(
    sqf.Transaction txn,
    Map<String, dynamic> rp, {
    int? subscriptionId,
    bool isLocked = false,
    bool autoActivate = true,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final globalProxy =
        (rp['GlobalProxy']?.toString().toLowerCase() ?? 'true') != 'false';

    final profileId = await txn.insert('routing_profiles', {
      'subscription_id': subscriptionId,
      'name': (rp['Name'] as String?)?.isNotEmpty == true
          ? rp['Name']
          : 'Импорт маршрутизации',
      'is_active': autoActivate ? 1 : 0,
      'is_locked': isLocked ? 1 : 0,
      'global_proxy': globalProxy ? 1 : 0,
      'route_order': rp['RouteOrder'] ?? 'block-proxy-direct',
      'domain_strategy': rp['DomainStrategy'] ?? 'IPIfNonMatch',
      'remote_dns_type': rp['RemoteDNSType'] ?? 'DoH',
      'remote_dns_domain':
          rp['RemoteDNSDomain'] ?? 'https://cloudflare-dns.com/dns-query',
      'remote_dns_ip': rp['RemoteDNSIP'] ?? '1.1.1.1',
      'domestic_dns_type': rp['DomesticDNSType'] ?? 'DoU',
      'domestic_dns_domain': rp['DomesticDNSDomain'] ?? '',
      'domestic_dns_ip': rp['DomesticDNSIP'] ?? '77.88.8.8',
      'dns_hosts_json': jsonEncode(rp['DnsHosts'] ?? {}),
      'geoip_url': rp['Geoipurl'] ?? '',
      'geosite_url': rp['Geositeurl'] ?? '',
      'created_at': now,
    });

    var order = 0;
    Future<void> addList(dynamic list, String action, bool isIp) async {
      if (list is! List) return;
      for (final raw in list) {
        final item = raw.toString().trim();
        if (item.isEmpty) continue;
        final lower = item.toLowerCase();
        var type = isIp ? 'ip_cidr' : 'domain_suffix';
        var val = item;
        if (lower.startsWith('geosite:')) {
          type = 'geosite';
          val = item.substring(8);
        } else if (lower.startsWith('geoip:')) {
          type = 'geoip';
          val = item.substring(6);
        } else if (lower.startsWith('regexp:')) {
          type = 'domain_regex';
          val = item.substring(7);
        } else if (lower.startsWith('full:')) {
          type = 'domain';
          val = item.substring(5);
        } else if (lower.startsWith('keyword:')) {
          type = 'domain_keyword';
          val = item.substring(8);
        } else if (lower.startsWith('domain:')) {
          type = 'domain_suffix';
          val = item.substring(7);
        }
        await txn.insert('routing_rules', {
          'profile_id': profileId,
          'rule_type': type,
          'value': val,
          'action': action,
          'sort_order': order++,
        });
      }
    }

    final routeOrder =
        (rp['RouteOrder']?.toString().trim().isNotEmpty == true)
            ? rp['RouteOrder'].toString().trim()
            : 'block-proxy-direct';
    final seenSteps = <String>{};
    Future<void> addStep(String step) async {
      switch (step) {
        case 'block':
          await addList(rp['BlockSites'], 'block', false);
          await addList(rp['BlockIp'], 'block', true);
          break;
        case 'proxy':
          await addList(rp['ProxySites'], 'proxy', false);
          await addList(rp['ProxyIp'], 'proxy', true);
          break;
        case 'direct':
          await addList(rp['DirectSites'], 'direct', false);
          await addList(rp['DirectIp'], 'direct', true);
          break;
      }
    }

    for (final rawStep in routeOrder.split('-')) {
      final step = rawStep.trim().toLowerCase();
      if (step == 'block' || step == 'proxy' || step == 'direct') {
        if (seenSteps.add(step)) {
          await addStep(step);
        }
      }
    }
    for (final fallbackStep in const ['block', 'proxy', 'direct']) {
      if (seenSteps.add(fallbackStep)) {
        await addStep(fallbackStep);
      }
    }
    return profileId;
  }

  Future<List<String>> getSelectedPerAppIdentifiers(String platform, String mode) async {
    final d = await db;
    final rows = await d.query(
      'app_split_rules',
      where: 'platform = ? AND mode = ? AND enabled = 1',
      whereArgs: [platform, mode],
    );
    return rows.map((r) => r['app_identifier'] as String).toList();
  }

  Future<void> togglePerAppRule({
    required String platform,
    required String mode,
    required String identifier,
    required String appName,
    required bool enabled,
  }) async {
    final d = await db;
    await d.delete(
      'app_split_rules',
      where: 'platform = ? AND mode = ? AND app_identifier = ? AND subscription_id IS NULL',
      whereArgs: [platform, mode, identifier],
    );
    if (enabled) {
      await d.insert('app_split_rules', {
        'platform': platform,
        'mode': mode,
        'app_identifier': identifier,
        'app_name': appName,
        'enabled': 1,
      });
    }
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  static String _normalizeServerName(String name) {
    final runes =
        name.runes.where((r) => r < 0x1F1E6 || r > 0x1F1FF).toList();
    final cleaned =
        String.fromCharCodes(runes).replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    return cleaned.isEmpty ? name.trim() : cleaned;
  }
}
