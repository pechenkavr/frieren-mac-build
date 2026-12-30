import 'dart:convert';

enum VpnConnectionState {
  disconnected,
  connecting,
  connected,
  disconnecting,
  error;

  static VpnConnectionState fromString(String? raw) {
    switch (raw) {
      case 'connecting':
        return VpnConnectionState.connecting;
      case 'connected':
        return VpnConnectionState.connected;
      case 'disconnecting':
        return VpnConnectionState.disconnecting;
      case 'error':
        return VpnConnectionState.error;
      default:
        return VpnConnectionState.disconnected;
    }
  }
}

class VpnStatusDto {
  final VpnConnectionState state;
  final int? connectedAt;
  final int? nodeId;
  final String? serverName;
  final String? tunnelMode;
  final int? socksPort;
  final int? httpPort;
  final String? errorCode;
  final String? errorMessage;

  const VpnStatusDto({
    required this.state,
    this.connectedAt,
    this.nodeId,
    this.serverName,
    this.tunnelMode,
    this.socksPort,
    this.httpPort,
    this.errorCode,
    this.errorMessage,
  });

  factory VpnStatusDto.fromJson(Map<String, dynamic> json) => VpnStatusDto(
        state: VpnConnectionState.fromString(json['state'] as String?),
        connectedAt: (json['connected_at'] as num?)?.toInt(),
        nodeId: (json['node_id'] as num?)?.toInt(),
        serverName: json['server_name'] as String?,
        tunnelMode: json['tunnel_mode'] as String?,
        socksPort: (json['socks_port'] as num?)?.toInt(),
        httpPort: (json['http_port'] as num?)?.toInt(),
        errorCode: json['error_code'] as String?,
        errorMessage: json['error_message'] as String?,
      );
}

class TrafficStatsDto {
  final int rxBps;
  final int txBps;
  final int rxTotal;
  final int txTotal;
  final int directRxTotal;
  final int directTxTotal;

  const TrafficStatsDto({
    this.rxBps = 0,
    this.txBps = 0,
    this.rxTotal = 0,
    this.txTotal = 0,
    this.directRxTotal = 0,
    this.directTxTotal = 0,
  });

  factory TrafficStatsDto.fromJson(Map<String, dynamic> json) => TrafficStatsDto(
        rxBps: (json['rx_bps'] as num?)?.toInt() ?? 0,
        txBps: (json['tx_bps'] as num?)?.toInt() ?? 0,
        rxTotal: (json['rx_total'] as num?)?.toInt() ?? 0,
        txTotal: (json['tx_total'] as num?)?.toInt() ?? 0,
        directRxTotal: (json['direct_rx_total'] as num?)?.toInt() ?? 0,
        directTxTotal: (json['direct_tx_total'] as num?)?.toInt() ?? 0,
      );
}

class LogEntryDto {
  final int timestamp;
  final String level;
  final String source;
  final String message;

  const LogEntryDto({
    required this.timestamp,
    required this.level,
    required this.source,
    required this.message,
  });

  factory LogEntryDto.fromJson(Map<String, dynamic> json) => LogEntryDto(
        timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
        level: json['level'] as String? ?? 'info',
        source: json['source'] as String? ?? 'core',
        message: json['message'] as String? ?? '',
      );
}

class VpnConflictReportDto {
  final bool hasConflict;
  final List<String> interfaces;
  final List<String> processes;
  final String proxyServer;
  final String summary;

  const VpnConflictReportDto({
    this.hasConflict = false,
    this.interfaces = const [],
    this.processes = const [],
    this.proxyServer = '',
    this.summary = '',
  });

  factory VpnConflictReportDto.fromJson(Map<String, dynamic> json) =>
      VpnConflictReportDto(
        hasConflict: json['has_conflict'] == true,
        interfaces: (json['interfaces'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        processes: (json['processes'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        proxyServer: json['proxy_server'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
      );
}

class DownloadProgressDto {
  final String task; // subscription | geosite | geoip | xray
  final String label;
  final int bytes;
  final int totalBytes;
  final double percent; // 0..100 or -1 if unknown
  final bool done;
  final String? error;

  const DownloadProgressDto({
    required this.task,
    required this.label,
    required this.bytes,
    required this.totalBytes,
    required this.percent,
    required this.done,
    this.error,
  });

  double? get fraction =>
      totalBytes > 0 && percent >= 0 ? (percent / 100.0).clamp(0.0, 1.0) : null;

  factory DownloadProgressDto.fromJson(Map<String, dynamic> json) =>
      DownloadProgressDto(
        task: json['task'] as String? ?? '',
        label: json['label'] as String? ?? '',
        bytes: (json['bytes'] as num?)?.toInt() ?? 0,
        totalBytes: (json['total_bytes'] as num?)?.toInt() ?? -1,
        percent: (json['percent'] as num?)?.toDouble() ?? -1,
        done: json['done'] == true,
        error: json['error'] as String?,
      );
}

class PingResultDto {
  final int nodeId;
  final int ms;
  final int doneCount;
  final int total;

  const PingResultDto({
    required this.nodeId,
    required this.ms,
    required this.doneCount,
    required this.total,
  });

  factory PingResultDto.fromJson(Map<String, dynamic> json) => PingResultDto(
        nodeId: (json['node_id'] as num?)?.toInt() ?? 0,
        ms: (json['ms'] as num?)?.toInt() ?? -1,
        doneCount: (json['done_count'] as num?)?.toInt() ?? 0,
        total: (json['total'] as num?)?.toInt() ?? 0,
      );
}

class GeoStatusDto {
  final String geoDir;
  final bool geoipExists;
  final bool geositeExists;
  final int geoipSize;
  final int geositeSize;
  final bool needsUpdate;

  const GeoStatusDto({
    this.geoDir = '',
    this.geoipExists = false,
    this.geositeExists = false,
    this.geoipSize = 0,
    this.geositeSize = 0,
    this.needsUpdate = false,
  });

  bool get isReady => geoipExists && geositeExists;

  factory GeoStatusDto.fromJson(Map<String, dynamic> json) {
    final ipOk = json['geoip_exists'] == true;
    final siteOk = json['geosite_exists'] == true;
    return GeoStatusDto(
      geoDir: json['geo_dir'] as String? ?? '',
      geoipExists: ipOk,
      geositeExists: siteOk,
      geoipSize: (json['geoip_size'] as num?)?.toInt() ?? 0,
      geositeSize: (json['geosite_size'] as num?)?.toInt() ?? 0,
      needsUpdate: json['needs_update'] is bool
          ? json['needs_update'] as bool
          : !(ipOk && siteOk),
    );
  }
}

class CoreVersionDto {
  final String version;
  final String xrayVersion;
  final String tunVersion;
  final String osInfo;
  final GeoStatusDto geoStatus;

  const CoreVersionDto({
    this.version = '1.0.0',
    this.xrayVersion = '',
    this.tunVersion = '',
    this.osInfo = '',
    this.geoStatus = const GeoStatusDto(),
  });

  factory CoreVersionDto.fromJson(Map<String, dynamic> json) => CoreVersionDto(
        version: json['version'] as String? ?? '1.0.0',
        xrayVersion: json['xray_version'] as String? ?? '',
        tunVersion: json['tun_version'] as String? ?? '',
        osInfo: json['os_info'] as String? ?? '',
        geoStatus: GeoStatusDto.fromJson(json),
      );
}

class InstalledAppInfo {
  final String identifier;
  final String name;
  final bool isSystem;

  const InstalledAppInfo({
    required this.identifier,
    required this.name,
    this.isSystem = false,
  });

  factory InstalledAppInfo.fromJson(Map<String, dynamic> json) => InstalledAppInfo(
        identifier: json['identifier'] as String? ?? '',
        name: json['name'] as String? ?? '',
        isSystem: json['is_system'] as bool? ?? false,
      );
}

class SubscriptionModel {
  final int id;
  final String title;
  final String? url;
  final int trafficUsed;
  final int trafficTotal;
  final int? expiresAt;
  final int updateIntervalHours;
  final String? supportUrl;
  final String? webPageUrl;
  final String? announceText;
  final String? providerId;
  final String? customUserAgent;
  final bool hideSettings;
  final bool alwaysHwid;
  final bool autoUpdateOnOpen;
  final bool pingOnOpen;
  final bool notifyBeforeExpire;
  final bool isJsonRestricted;
  final bool isFrierenNative;
  final String? fullXrayJson;
  final int? lastUpdatedAt;
  final String? lastError;

  const SubscriptionModel({
    required this.id,
    required this.title,
    this.url,
    this.trafficUsed = 0,
    this.trafficTotal = 0,
    this.expiresAt,
    this.updateIntervalHours = 24,
    this.supportUrl,
    this.webPageUrl,
    this.announceText,
    this.providerId,
    this.customUserAgent,
    this.hideSettings = false,
    this.alwaysHwid = false,
    this.autoUpdateOnOpen = false,
    this.pingOnOpen = false,
    this.notifyBeforeExpire = false,
    this.isJsonRestricted = false,
    this.isFrierenNative = false,
    this.fullXrayJson,
    this.lastUpdatedAt,
    this.lastError,
  });

  factory SubscriptionModel.fromRow(Map<String, Object?> r) => SubscriptionModel(
        id: r['id'] as int,
        title: r['title'] as String,
        url: r['url'] as String?,
        trafficUsed: (r['traffic_used'] as int?) ?? 0,
        trafficTotal: (r['traffic_total'] as int?) ?? 0,
        expiresAt: r['expires_at'] as int?,
        updateIntervalHours: (r['update_interval_hours'] as int?) ?? 24,
        supportUrl: r['support_url'] as String?,
        webPageUrl: r['web_page_url'] as String?,
        announceText: r['announce_text'] as String?,
        providerId: r['provider_id'] as String?,
        customUserAgent: r['custom_user_agent'] as String?,
        hideSettings: (r['hide_settings'] as int? ?? 0) == 1,
        alwaysHwid: (r['always_hwid'] as int? ?? 0) == 1,
        autoUpdateOnOpen: (r['auto_update_on_open'] as int? ?? 0) == 1,
        pingOnOpen: (r['ping_on_open'] as int? ?? 0) == 1,
        notifyBeforeExpire: (r['notify_before_expire'] as int? ?? 0) == 1,
        isJsonRestricted: (r['is_json_restricted'] as int? ?? 0) == 1,
        isFrierenNative: (r['is_frieren_native'] as int? ?? 0) == 1,
        fullXrayJson: r['full_xray_json'] as String?,
        lastUpdatedAt: r['last_updated_at'] as int?,
        lastError: r['last_error'] as String?,
      );
}

class ServerNodeModel {
  final int id;
  final int subscriptionId;
  final String name;
  final String? countryCode;
  final String protocol;
  final String address;
  final int port;
  final String rawUri;
  final String outboundJson;
  final int? lastPingMs;

  const ServerNodeModel({
    required this.id,
    required this.subscriptionId,
    required this.name,
    this.countryCode,
    required this.protocol,
    required this.address,
    required this.port,
    required this.rawUri,
    required this.outboundJson,
    this.lastPingMs,
  });

  factory ServerNodeModel.fromRow(Map<String, Object?> r) => ServerNodeModel(
        id: r['id'] as int,
        subscriptionId: r['subscription_id'] as int,
        name: r['name'] as String,
        countryCode: r['country_code'] as String?,
        protocol: r['protocol'] as String,
        address: r['address'] as String,
        port: r['port'] as int,
        rawUri: r['raw_uri'] as String,
        outboundJson: r['outbound_json'] as String,
        lastPingMs: r['last_ping_ms'] as int?,
      );

  Map<String, dynamic> get decodedOutbound =>
      jsonDecode(outboundJson) as Map<String, dynamic>;
}

class RoutingRuleModel {
  final int id;
  final int profileId;
  final String ruleType;
  final String value;
  final String action;
  final bool enabled;

  const RoutingRuleModel({
    required this.id,
    required this.profileId,
    required this.ruleType,
    required this.value,
    required this.action,
    this.enabled = true,
  });

  factory RoutingRuleModel.fromRow(Map<String, Object?> r) => RoutingRuleModel(
        id: r['id'] as int,
        profileId: r['profile_id'] as int,
        ruleType: r['rule_type'] as String,
        value: r['value'] as String,
        action: r['action'] as String,
        enabled: (r['enabled'] as int? ?? 1) == 1,
      );
}

class RoutingProfileModel {
  final int id;
  final int? subscriptionId;
  final String name;
  final bool isActive;
  final bool isLocked;
  final bool globalProxy;
  final String routeOrder;
  final String domainStrategy;
  final String remoteDnsType;
  final String remoteDnsDomain;
  final String remoteDnsIp;
  final String domesticDnsType;
  final String domesticDnsDomain;
  final String domesticDnsIp;
  final String dnsHostsJson;
  final String geoipUrl;
  final String geositeUrl;

  const RoutingProfileModel({
    required this.id,
    this.subscriptionId,
    required this.name,
    required this.isActive,
    this.isLocked = false,
    this.globalProxy = true,
    this.routeOrder = 'block-proxy-direct',
    this.domainStrategy = 'IPIfNonMatch',
    this.remoteDnsType = 'DoH',
    this.remoteDnsDomain = 'https://cloudflare-dns.com/dns-query',
    this.remoteDnsIp = '1.1.1.1',
    this.domesticDnsType = 'DoU',
    this.domesticDnsDomain = '',
    this.domesticDnsIp = '77.88.8.8',
    this.dnsHostsJson = '{}',
    this.geoipUrl = '',
    this.geositeUrl = '',
  });

  factory RoutingProfileModel.fromRow(Map<String, Object?> r) => RoutingProfileModel(
        id: r['id'] as int,
        subscriptionId: r['subscription_id'] as int?,
        name: r['name'] as String,
        isActive: (r['is_active'] as int? ?? 0) == 1,
        isLocked: (r['is_locked'] as int? ?? 0) == 1,
        globalProxy: (r['global_proxy'] as int? ?? 1) == 1,
        routeOrder: r['route_order'] as String? ?? 'block-proxy-direct',
        domainStrategy: r['domain_strategy'] as String? ?? 'IPIfNonMatch',
        remoteDnsType: r['remote_dns_type'] as String? ?? 'DoH',
        remoteDnsDomain:
            r['remote_dns_domain'] as String? ?? 'https://cloudflare-dns.com/dns-query',
        remoteDnsIp: r['remote_dns_ip'] as String? ?? '1.1.1.1',
        domesticDnsType: r['domestic_dns_type'] as String? ?? 'DoU',
        domesticDnsDomain: r['domestic_dns_domain'] as String? ?? '',
        domesticDnsIp: r['domestic_dns_ip'] as String? ?? '77.88.8.8',
        dnsHostsJson: r['dns_hosts_json'] as String? ?? '{}',
        geoipUrl: r['geoip_url'] as String? ?? '',
        geositeUrl: r['geosite_url'] as String? ?? '',
      );
}

class AppSettingsModel {
  final int? activeSubscriptionId;
  final int? activeNodeId;
  final String tunnelMode; // tun | system_proxy
  final String perAppMode; // off | allow | bypass
  final String pingType; // proxy_get | proxy_head | tcp | icmp
  final String pingDisplay; // ms | icon
  final String pingTestUrl;
  final bool pingOnLaunch;
  final bool autoSelectFastest;
  final bool fragmentEnabled;
  final String fragmentPackets;
  final String fragmentLength;
  final String fragmentInterval;
  final bool muxEnabled;
  final int muxConcurrency;
  final bool fakeDnsEnabled;
  final bool sniffingEnabled;
  final bool allowInsecure;
  final String ipv6Mode;
  final int socksPort;
  final int httpPort;
  final bool lanSharing;
  final bool autoConnectOnBoot;
  final bool sendHwidDefault;
  final bool interceptHappLinks;
  final String hwid;
  final String themeMode; // system | light | dark
  final String locale;

  const AppSettingsModel({
    this.activeSubscriptionId,
    this.activeNodeId,
    this.tunnelMode = 'tun',
    this.perAppMode = 'off',
    this.pingType = 'proxy_get',
    this.pingDisplay = 'ms',
    this.pingTestUrl = 'https://cp.cloudflare.com/generate_204',
    this.pingOnLaunch = false,
    this.autoSelectFastest = false,
    this.fragmentEnabled = false,
    this.fragmentPackets = 'tlshello',
    this.fragmentLength = '10-20',
    this.fragmentInterval = '10-20',
    this.muxEnabled = false,
    this.muxConcurrency = 8,
    this.fakeDnsEnabled = false,
    this.sniffingEnabled = true,
    this.allowInsecure = false,
    this.ipv6Mode = 'prefer_v4',
    this.socksPort = 10808,
    this.httpPort = 10809,
    this.lanSharing = false,
    this.autoConnectOnBoot = false,
    this.sendHwidDefault = true,
    this.interceptHappLinks = true,
    required this.hwid,
    this.themeMode = 'system',
    this.locale = 'ru',
  });

  factory AppSettingsModel.fromRow(Map<String, Object?> r) => AppSettingsModel(
        activeSubscriptionId: r['active_subscription_id'] as int?,
        activeNodeId: r['active_node_id'] as int?,
        tunnelMode: r['tunnel_mode'] as String? ?? 'tun',
        perAppMode: r['per_app_mode'] as String? ?? 'off',
        pingType: r['ping_type'] as String? ?? 'proxy_get',
        pingDisplay: r['ping_display'] as String? ?? 'ms',
        pingTestUrl:
            r['ping_test_url'] as String? ?? 'https://cp.cloudflare.com/generate_204',
        pingOnLaunch: (r['ping_on_launch'] as int? ?? 0) == 1,
        autoSelectFastest: (r['auto_select_fastest'] as int? ?? 0) == 1,
        fragmentEnabled: (r['fragment_enabled'] as int? ?? 0) == 1,
        fragmentPackets: r['fragment_packets'] as String? ?? 'tlshello',
        fragmentLength: r['fragment_length'] as String? ?? '10-20',
        fragmentInterval: r['fragment_interval'] as String? ?? '10-20',
        muxEnabled: (r['mux_enabled'] as int? ?? 0) == 1,
        muxConcurrency: r['mux_concurrency'] as int? ?? 8,
        fakeDnsEnabled: (r['fake_dns_enabled'] as int? ?? 0) == 1,
        sniffingEnabled: (r['sniffing_enabled'] as int? ?? 1) == 1,
        allowInsecure: (r['allow_insecure'] as int? ?? 0) == 1,
        ipv6Mode: r['ipv6_mode'] as String? ?? 'prefer_v4',
        socksPort: r['socks_port'] as int? ?? 10808,
        httpPort: r['http_port'] as int? ?? 10809,
        lanSharing: (r['lan_sharing'] as int? ?? 0) == 1,
        autoConnectOnBoot: (r['auto_connect_on_boot'] as int? ?? 0) == 1,
        sendHwidDefault: (r['send_hwid_default'] as int? ?? 1) == 1,
        interceptHappLinks: (r['intercept_happ_links'] as int? ?? 1) == 1,
        hwid: r['hwid'] as String? ?? '',
        themeMode: r['theme_mode'] as String? ?? 'system',
        locale: r['locale'] as String? ?? 'ru',
      );
}
