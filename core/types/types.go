package types

import (
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
)

// VpnState represents the lifecycle state of the VPN tunnel.
type VpnState string

const (
	StateDisconnected  VpnState = "disconnected"
	StateConnecting    VpnState = "connecting"
	StateConnected     VpnState = "connected"
	StateDisconnecting VpnState = "disconnecting"
	StateError         VpnState = "error"
)

// TunnelMode defines how traffic is captured on the host OS.
type TunnelMode string

const (
	TunnelModeTun         TunnelMode = "tun"
	TunnelModeXrayTun     TunnelMode = "xray_tun"
	TunnelModeSingBox     TunnelMode = "sing_box"
	TunnelModeSystemProxy TunnelMode = "system_proxy"
)

// TunConfig carries OS-level TUN interface parameters.
type TunConfig struct {
	FD                int    `json:"fd"`
	MTU               int    `json:"mtu"`
	InterfaceName     string `json:"interface_name"`
	IPv4Addr          string `json:"ipv4_addr"`
	IPv6Addr          string `json:"ipv6_addr"`
	OutboundInterface string `json:"outbound_interface,omitempty"`
}

// RoutingRule represents a single traffic steering rule.
type RoutingRule struct {
	Type   string `json:"type"`   // domain, domain_suffix, domain_keyword, domain_regex, ip_cidr, geosite, geoip
	Value  string `json:"value"`  // e.g. category-ru, 10.0.0.0/8, example.com
	Action string `json:"action"` // proxy, direct, block
}

// RoutingConfig defines the active routing profile passed into configbuilder.
type RoutingConfig struct {
	Name           string        `json:"name,omitempty"`
	GlobalProxy    bool          `json:"global_proxy"`
	RouteOrder     string        `json:"route_order"`     // block-proxy-direct, etc.
	DomainStrategy string        `json:"domain_strategy"` // IPIfNonMatch, AsIs, IPOnDemand
	Rules          []RoutingRule `json:"rules"`
	GeoDir         string        `json:"geo_dir"`
	GeoIPURL       string        `json:"geoip_url,omitempty"`
	GeoSiteURL     string        `json:"geosite_url,omitempty"`
}

// PerAppConfig specifies split-tunneling applications.
type PerAppConfig struct {
	Mode        string   `json:"mode"`        // off, allow, bypass
	Identifiers []string `json:"identifiers"` // Android package names or Windows exe names
}

// DnsConfig controls Remote, Domestic, FakeDNS, and static Hosts.
type DnsConfig struct {
	RemoteType     string              `json:"remote_type"`               // DoH, DoT, DoU, FakeDNS
	RemoteDomain   string              `json:"remote_domain"`             // e.g. https://cloudflare-dns.com/dns-query
	RemoteIP       string              `json:"remote_ip"`                 // e.g. 1.1.1.1
	DomesticType   string              `json:"domestic_type"`             // DoU, DoH, DoT
	DomesticDomain string              `json:"domestic_domain,omitempty"` // e.g. https://dns10.quad9.net/dns-query
	DomesticIP     string              `json:"domestic_ip"`               // e.g. 77.88.8.8
	FakeDNS        bool                `json:"fake_dns"`
	Hosts          map[string]string   `json:"hosts,omitempty"`
	ResolvedHosts  map[string][]string `json:"resolved_hosts,omitempty"`
	DisableCache   bool                `json:"disable_cache,omitempty"`
}

// FragmentConfig controls Xray TLS ClientHello fragmentation against DPI.
type FragmentConfig struct {
	Enabled  bool   `json:"enabled"`
	Packets  string `json:"packets"`   // tlshello or 1-3
	Length   string `json:"length"`    // e.g. 10-20
	Interval string `json:"interval"`  // e.g. 10-20
	MaxSplit string `json:"max_split,omitempty"`
}

// MuxConfig controls Xray multiplexing.
type MuxConfig struct {
	Enabled     bool `json:"enabled"`
	Concurrency int  `json:"concurrency"`
}

// AdvancedConfig bundles Xray tuning knobs.
type AdvancedConfig struct {
	Fragment      FragmentConfig `json:"fragment"`
	Mux           MuxConfig      `json:"mux"`
	Sniffing      bool           `json:"sniffing"`
	AllowInsecure bool           `json:"allow_insecure"`
	IPv6Mode      string         `json:"ipv6_mode"` // disable, enable, prefer_v4
	SocksPort     int            `json:"socks_port"`
	HTTPPort      int            `json:"http_port"`
	LanSharing    bool           `json:"lan_sharing"`
	DisableLog    bool           `json:"disable_log,omitempty"`
}

// StartRequest is the unified payload for vpn.start and vpn.restart.
type StartRequest struct {
	NodeID       int64           `json:"node_id"`
	ServerName   string          `json:"server_name,omitempty"`
	TunnelMode   TunnelMode      `json:"tunnel_mode"`
	Tun          TunConfig       `json:"tun"`
	OutboundJSON json.RawMessage `json:"outbound_json"`
	FullXrayJSON json.RawMessage `json:"full_xray_json,omitempty"`
	Routing      RoutingConfig   `json:"routing"`
	PerApp       PerAppConfig    `json:"per_app"`
	DNS          DnsConfig       `json:"dns"`
	Advanced     AdvancedConfig  `json:"advanced"`
}

// VpnStatus describes the current runtime state.
type VpnStatus struct {
	State       VpnState   `json:"state"`
	ConnectedAt int64      `json:"connected_at,omitempty"`
	NodeID      int64      `json:"node_id,omitempty"`
	ServerName  string     `json:"server_name,omitempty"`
	TunnelMode  TunnelMode `json:"tunnel_mode,omitempty"`
	SocksPort   int        `json:"socks_port,omitempty"`
	HTTPPort    int        `json:"http_port,omitempty"`
	ErrorCode   string     `json:"error_code,omitempty"`
	ErrorMsg    string     `json:"error_message,omitempty"`
}

// TrafficStats reports live speed and session byte counters (proxy + direct).
type TrafficStats struct {
	RxBps         int64 `json:"rx_bps"`
	TxBps         int64 `json:"tx_bps"`
	RxTotal       int64 `json:"rx_total"`
	TxTotal       int64 `json:"tx_total"`
	DirectRxTotal int64 `json:"direct_rx_total"`
	DirectTxTotal int64 `json:"direct_tx_total"`
}

// LogEntry represents a single log line emitted to the UI.
type LogEntry struct {
	Timestamp int64  `json:"timestamp"`
	Level     string `json:"level"`  // info, warn, error
	Source    string `json:"source"` // xray, tun, core
	Message   string `json:"message"`
}

// ParsedNode is a normalized proxy node extracted from URI or JSON.
type ParsedNode struct {
	Name         string          `json:"name"`
	CountryCode  string          `json:"country_code,omitempty"`
	Protocol     string          `json:"protocol"`
	Address      string          `json:"address"`
	Port         int             `json:"port"`
	RawURI       string          `json:"raw_uri"`
	OutboundJSON json.RawMessage `json:"outbound_json"`
}

// HappRoutingProfile matches the JSON schema produced by routing.happ.su and Happ headers.
type HappRoutingProfile struct {
	Name              string            `json:"Name"`
	GlobalProxy       string            `json:"GlobalProxy"`
	RouteOrder        string            `json:"RouteOrder"`
	DirectSites       []string          `json:"DirectSites"`
	DirectIP          []string          `json:"DirectIp"`
	ProxySites        []string          `json:"ProxySites"`
	ProxyIP           []string          `json:"ProxyIp"`
	BlockSites        []string          `json:"BlockSites"`
	BlockIP           []string          `json:"BlockIp"`
	RemoteDNSType     string            `json:"RemoteDNSType"`
	RemoteDNSDomain   string            `json:"RemoteDNSDomain"`
	RemoteDNSIP       string            `json:"RemoteDNSIP"`
	DomesticDNSType   string            `json:"DomesticDNSType"`
	DomesticDNSDomain string            `json:"DomesticDNSDomain"`
	DomesticDNSIP     string            `json:"DomesticDNSIP"`
	DnsHosts          map[string]string `json:"DnsHosts"`
	DomainStrategy    string            `json:"DomainStrategy"`
	GeoIPURL          string            `json:"Geoipurl"`
	GeoSiteURL        string            `json:"Geositeurl"`
	FakeDNS           string            `json:"FakeDNS"`
}

// UnmarshalJSON accepts boolean/numeric GlobalProxy & FakeDNS and array-valued DnsHosts
// so provider routing profiles never fail silently on valid JSON variations.
func (p *HappRoutingProfile) UnmarshalJSON(data []byte) error {
	type rawProfile struct {
		Name              string         `json:"Name"`
		GlobalProxy       any            `json:"GlobalProxy"`
		RouteOrder        string         `json:"RouteOrder"`
		DirectSites       []string       `json:"DirectSites"`
		DirectIP          []string       `json:"DirectIp"`
		ProxySites        []string       `json:"ProxySites"`
		ProxyIP           []string       `json:"ProxyIp"`
		BlockSites        []string       `json:"BlockSites"`
		BlockIP           []string       `json:"BlockIp"`
		RemoteDNSType     string         `json:"RemoteDNSType"`
		RemoteDNSDomain   string         `json:"RemoteDNSDomain"`
		RemoteDNSIP       string         `json:"RemoteDNSIP"`
		DomesticDNSType   string         `json:"DomesticDNSType"`
		DomesticDNSDomain string         `json:"DomesticDNSDomain"`
		DomesticDNSIP     string         `json:"DomesticDNSIP"`
		DnsHosts          map[string]any `json:"DnsHosts"`
		DomainStrategy    string         `json:"DomainStrategy"`
		GeoIPURL          string         `json:"Geoipurl"`
		GeoSiteURL        string         `json:"Geositeurl"`
		FakeDNS           any            `json:"FakeDNS"`
	}
	var rp rawProfile
	if err := json.Unmarshal(data, &rp); err != nil {
		return err
	}
	anyToBoolStr := func(v any) string {
		switch x := v.(type) {
		case string:
			return strings.TrimSpace(x)
		case bool:
			return strconv.FormatBool(x)
		case float64:
			if x != 0 {
				return "true"
			}
			return "false"
		default:
			return ""
		}
	}
	hosts := map[string]string{}
	for k, v := range rp.DnsHosts {
		switch x := v.(type) {
		case string:
			if strings.TrimSpace(x) != "" {
				hosts[k] = strings.TrimSpace(x)
			}
		case []any:
			var parts []string
			for _, it := range x {
				if s := strings.TrimSpace(fmt.Sprint(it)); s != "" {
					parts = append(parts, s)
				}
			}
			if len(parts) > 0 {
				hosts[k] = strings.Join(parts, ",")
			}
		case nil:
		default:
			hosts[k] = fmt.Sprint(x)
		}
	}
	if len(hosts) == 0 {
		hosts = nil
	}
	*p = HappRoutingProfile{
		Name:              rp.Name,
		GlobalProxy:       anyToBoolStr(rp.GlobalProxy),
		RouteOrder:        rp.RouteOrder,
		DirectSites:       rp.DirectSites,
		DirectIP:          rp.DirectIP,
		ProxySites:        rp.ProxySites,
		ProxyIP:           rp.ProxyIP,
		BlockSites:        rp.BlockSites,
		BlockIP:           rp.BlockIP,
		RemoteDNSType:     rp.RemoteDNSType,
		RemoteDNSDomain:   rp.RemoteDNSDomain,
		RemoteDNSIP:       rp.RemoteDNSIP,
		DomesticDNSType:   rp.DomesticDNSType,
		DomesticDNSDomain: rp.DomesticDNSDomain,
		DomesticDNSIP:     rp.DomesticDNSIP,
		DnsHosts:          hosts,
		DomainStrategy:    rp.DomainStrategy,
		GeoIPURL:          rp.GeoIPURL,
		GeoSiteURL:        rp.GeoSiteURL,
		FakeDNS:           anyToBoolStr(rp.FakeDNS),
	}
	return nil
}

// UserInfo represents parsed Subscription-Userinfo metrics.
type UserInfo struct {
	Upload   int64 `json:"upload"`
	Download int64 `json:"download"`
	Total    int64 `json:"total"`
	Expire   int64 `json:"expire"`
}

// SubscriptionMeta captures all Happ-compatible subscription parameters.
type SubscriptionMeta struct {
	Title               string        `json:"title"`
	UserInfo            *UserInfo     `json:"userinfo,omitempty"`
	UpdateIntervalHours int           `json:"update_interval_hours"`
	SupportURL          string        `json:"support_url,omitempty"`
	WebPageURL          string        `json:"web_page_url,omitempty"`
	Announce            string        `json:"announce,omitempty"`
	ProviderID          string        `json:"provider_id,omitempty"`
	CustomUserAgent     string        `json:"custom_user_agent,omitempty"`
	HideSettings        bool          `json:"hide_settings"`
	AlwaysHWID          bool          `json:"always_hwid"`
	AutoUpdateOnOpen    bool          `json:"auto_update_on_open"`
	PingOnOpen          bool          `json:"ping_on_open"`
	NotifyBeforeExpire  bool          `json:"notify_before_expire"`
	IsJSONRestricted    bool          `json:"is_json_restricted"`
	IsFrierenNative     bool          `json:"is_frieren_native"`
	PerApp              *PerAppConfig `json:"per_app,omitempty"`
	Fragment            *FragmentConfig `json:"fragment,omitempty"`
	PingType            string        `json:"ping_type,omitempty"`
}

// SubscriptionResult is returned by subscription.fetch.
type SubscriptionResult struct {
	URL            string              `json:"url"`
	Meta           SubscriptionMeta    `json:"meta"`
	Nodes          []ParsedNode        `json:"nodes"`
	RoutingProfile *HappRoutingProfile `json:"routing_profile,omitempty"`
	FullXrayJSON   json.RawMessage     `json:"full_xray_json,omitempty"`
}

// ParseRequest is input for import.parse.
type ParseRequest struct {
	RawInput  string `json:"raw_input"`
	LocalHWID string `json:"local_hwid"`
}

// ParseResult classifies arbitrary user input (URL, URI, routing, per-app, JSON).
type ParseResult struct {
	Type           string              `json:"type"` // subscription_url, nodes, routing, per_app, error
	URL            string              `json:"url,omitempty"`
	Nodes          []ParsedNode        `json:"nodes,omitempty"`
	Meta           *SubscriptionMeta   `json:"meta,omitempty"`
	RoutingProfile *HappRoutingProfile `json:"routing_profile,omitempty"`
	AutoActivate   bool                `json:"auto_activate,omitempty"`
	PerAppAction   string              `json:"per_app_action,omitempty"` // add, set
	PerApp         *PerAppConfig       `json:"per_app,omitempty"`
	ErrorCode      string              `json:"error_code,omitempty"`
	ErrorMessage   string              `json:"error_message,omitempty"`
}

// DeviceHeaders are sent to subscription providers when fetching links.
type DeviceHeaders struct {
	HWID        string `json:"x-hwid"`
	DeviceOS    string `json:"x-device-os"`
	VerOS       string `json:"x-ver-os"`
	DeviceModel string `json:"x-device-model"`
	UserAgent   string `json:"user_agent"`
}

// FetchSubscriptionRequest is input for subscription.fetch.
type FetchSubscriptionRequest struct {
	URL      string        `json:"url"`
	SendHWID bool          `json:"send_hwid"`
	Headers  DeviceHeaders `json:"headers"`
}

// NodeTarget identifies a node for ping.batch.
type NodeTarget struct {
	ID           int64           `json:"id"`
	Address      string          `json:"address"`
	Port         int             `json:"port"`
	OutboundJSON json.RawMessage `json:"outbound_json"`
}

// PingBatchRequest configures parallel latency probing.
type PingBatchRequest struct {
	PingType        string       `json:"ping_type"` // proxy_get, proxy_head, tcp, icmp
	TestURL         string       `json:"test_url"`
	TimeoutMs       int          `json:"timeout_ms"`
	Concurrency     int          `json:"concurrency"`
	AllowInsecure   bool         `json:"allow_insecure,omitempty"`
	DirectInterface string       `json:"direct_interface,omitempty"`
	Nodes           []NodeTarget `json:"nodes"`
}

// PingBatchResult maps node IDs to latency in ms (-1 on timeout/error).
type PingBatchResult struct {
	Results map[int64]int `json:"results"`
}

// PingResultEvent reports incremental latency per node while pingBatch runs.
type PingResultEvent struct {
	Task      string `json:"task"`
	NodeID    int64  `json:"node_id"`
	Ms        int    `json:"ms"`
	DoneCount int    `json:"done_count"`
	Total     int    `json:"total"`
}

// ConflictReport describes another active VPN adapter, process, or system proxy.
type ConflictReport struct {
	HasConflict bool     `json:"has_conflict"`
	Interfaces  []string `json:"interfaces,omitempty"`
	Processes   []string `json:"processes,omitempty"`
	ProxyServer string   `json:"proxy_server,omitempty"`
	Summary     string   `json:"summary,omitempty"`
}

// DownloadProgress reports streaming download progress to the UI.
type DownloadProgress struct {
	Task       string  `json:"task"` // subscription, geosite, geoip, xray
	Label      string  `json:"label"`
	Bytes      int64   `json:"bytes"`
	TotalBytes int64   `json:"total_bytes"`
	Percent    float64 `json:"percent"`
	Done       bool    `json:"done"`
	Error      string  `json:"error,omitempty"`
}

// CoreVersionInfo describes embedded core, Xray-core, TUN driver, and geo asset versions/status.
type CoreVersionInfo struct {
	Version       string `json:"version"`
	XrayVersion   string `json:"xray_version"`
	TunVersion    string `json:"tun_version,omitempty"`
	OsInfo        string `json:"os_info,omitempty"`
	GeoDir        string `json:"geo_dir,omitempty"`
	GeoIPExists   bool   `json:"geoip_exists"`
	GeoSiteExists bool   `json:"geosite_exists"`
	GeoIPSize     int64  `json:"geoip_size"`
	GeoSiteSize   int64  `json:"geosite_size"`
}
