package configbuilder

import (
	"encoding/json"
	"net"
	"testing"

	"frieren.vpn/core/types"
	core "github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"
)

func TestBuildXrayConfigFragmentFakeDNSAndVisionMuxGuard(t *testing.T) {
	// Vision flow must suppress Mux to keep XTLS Vision valid, while Fragment creates a dialerProxy.
	outbound := json.RawMessage(`{
		"tag": "proxy",
		"protocol": "vless",
		"settings": {
			"vnext": [{
				"address": "1.2.3.4",
				"port": 443,
				"users": [{"id": "11111111-1111-1111-1111-111111111111", "encryption": "none", "flow": "xtls-rprx-vision"}]
			}]
		},
		"streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"serverName": "google.com", "fingerprint": "chrome", "publicKey": "n8PWdAz7vVxt426yzLmJM1xBHbSJbXrRIDAzUR9YD14", "shortId": "331415"}}
	}`)

	rawCfg, err := BuildXrayConfig(types.StartRequest{
		NodeID:       1,
		TunnelMode:   types.TunnelModeTun,
		OutboundJSON: outbound,
		Routing: types.RoutingConfig{
			GlobalProxy:    true,
			DomainStrategy: "IPIfNonMatch",
			Rules: []types.RoutingRule{
				{Type: "geosite", Value: "category-ru", Action: "direct"},
				{Type: "geoip", Value: "ru", Action: "direct"},
				{Type: "geosite", Value: "category-ads-all", Action: "block"},
			},
		},
		DNS: types.DnsConfig{
			RemoteType:   "DoH",
			RemoteDomain: "https://cloudflare-dns.com/dns-query",
			DomesticIP:   "77.88.8.8",
			FakeDNS:      true,
		},
		Advanced: types.AdvancedConfig{
			Fragment:  types.FragmentConfig{Enabled: true, Packets: "tlshello", Length: "10-20", Interval: "10-20"},
			Mux:       types.MuxConfig{Enabled: true, Concurrency: 8},
			Sniffing:  true,
			SocksPort: 10808,
			HTTPPort:  10809,
		},
	})
	if err != nil {
		t.Fatalf("BuildXrayConfig failed: %v", err)
	}

	var cfg map[string]any
	if err := json.Unmarshal(rawCfg, &cfg); err != nil {
		t.Fatalf("invalid generated JSON: %v", err)
	}

	if _, ok := cfg["fakedns"]; !ok {
		t.Fatalf("expected fakedns section in config")
	}

	outbounds := cfg["outbounds"].([]any)
	proxy := outbounds[0].(map[string]any)
	if _, hasMux := proxy["mux"]; hasMux {
		t.Fatalf("mux must not be injected when xtls-rprx-vision flow is used")
	}

	ss := proxy["streamSettings"].(map[string]any)
	sockopt := ss["sockopt"].(map[string]any)
	if sockopt["dialerProxy"] != "fragment" {
		t.Fatalf("expected dialerProxy=fragment, got %v", sockopt["dialerProxy"])
	}

	foundFragmentOutbound := false
	for _, ob := range outbounds {
		m := ob.(map[string]any)
		if m["tag"] == "fragment" {
			foundFragmentOutbound = true
		}
	}
	if !foundFragmentOutbound {
		t.Fatalf("expected fragment outbound to be present")
	}

	if _, _, err := LoadXrayConfig(types.StartRequest{
		NodeID:       1,
		TunnelMode:   types.TunnelModeTun,
		OutboundJSON: outbound,
		Routing:      types.RoutingConfig{GlobalProxy: true},
		Advanced: types.AdvancedConfig{
			AllowInsecure: true,
			SocksPort:     0,
			HTTPPort:      0,
		},
	}); err != nil {
		t.Fatalf("LoadXrayConfig failed without geo assets / with allowInsecure: %v", err)
	}
}

func TestAutoPortFallbackAndIPv6DNS(t *testing.T) {
	// Occupy a port to verify pickAvailablePort chooses another free port cleanly.
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	busyPort := ln.Addr().(*net.TCPAddr).Port

	outbound := json.RawMessage(`{
		"tag": "proxy",
		"protocol": "vless",
		"settings": {"vnext": [{"address": "1.2.3.4", "port": 443, "users": [{"id": "11111111-1111-1111-1111-111111111111", "encryption": "none"}]}]},
		"streamSettings": {"network": "tcp", "security": "none"}
	}`)

	rawCfg, err := BuildXrayConfig(types.StartRequest{
		OutboundJSON: outbound,
		Routing:      types.RoutingConfig{GlobalProxy: true},
		Advanced: types.AdvancedConfig{
			IPv6Mode:  "enable",
			SocksPort: busyPort,
			HTTPPort:  0,
		},
	})
	if err != nil {
		t.Fatalf("BuildXrayConfig failed: %v", err)
	}

	var cfg map[string]any
	if err := json.Unmarshal(rawCfg, &cfg); err != nil {
		t.Fatal(err)
	}
	dns := cfg["dns"].(map[string]any)
	if dns["queryStrategy"] != "UseIP" {
		t.Fatalf("expected UseIP for ipv6Mode=enable, got %v", dns["queryStrategy"])
	}
	inbounds := cfg["inbounds"].([]any)
	socksIn := inbounds[0].(map[string]any)
	chosenPort := int(socksIn["port"].(float64))
	if chosenPort == busyPort || chosenPort <= 0 {
		t.Fatalf("expected fallback free port != %d, got %d", busyPort, chosenPort)
	}
}

func TestLegacyHysteria2NormalizationAndTunSockopt(t *testing.T) {
	legacyHy2 := json.RawMessage(`{
		"tag": "proxy",
		"protocol": "hysteria2",
		"settings": {
			"address": "hy2.example.com",
			"port": 443,
			"password": "secret-password",
			"sni": "hy2.example.com",
			"insecure": true,
			"obfs": "salamander",
			"obfs_pwd": "obfs-secret"
		}
	}`)

	req := types.StartRequest{
		NodeID:     2,
		TunnelMode: types.TunnelModeTun,
		Tun: types.TunConfig{
			OutboundInterface: "Wi-Fi",
		},
		OutboundJSON: legacyHy2,
		Routing:      types.RoutingConfig{GlobalProxy: true},
		DNS: types.DnsConfig{
			FakeDNS: true,
			ResolvedHosts: map[string][]string{
				"hy2.example.com": {"1.2.3.4"},
			},
		},
	}

	if _, _, err := LoadXrayConfig(req); err != nil {
		t.Fatalf("LoadXrayConfig failed for legacy hysteria2: %v", err)
	}

	rawCfg, err := BuildXrayConfig(req)
	if err != nil {
		t.Fatalf("BuildXrayConfig failed: %v", err)
	}
	var cfg map[string]any
	if err := json.Unmarshal(rawCfg, &cfg); err != nil {
		t.Fatal(err)
	}
	outbounds := cfg["outbounds"].([]any)
	proxy := outbounds[0].(map[string]any)
	if proxy["protocol"] != "hysteria" {
		t.Fatalf("expected protocol hysteria, got %v", proxy["protocol"])
	}
	ss := proxy["streamSettings"].(map[string]any)
	sockopt := ss["sockopt"].(map[string]any)
	if sockopt["interface"] != "Wi-Fi" {
		t.Fatalf("expected proxy sockopt.interface=Wi-Fi, got %v", sockopt["interface"])
	}
	if sockopt["domainStrategy"] != "UseIPv4" {
		t.Fatalf("expected proxy sockopt.domainStrategy=UseIPv4 in TUN mode (prefer_v4), got %v", sockopt["domainStrategy"])
	}
	dnsMap := cfg["dns"].(map[string]any)
	hostsMap := dnsMap["hosts"].(map[string]any)
	if _, hasHost := hostsMap["hy2.example.com"]; !hasHost {
		t.Fatalf("expected pre-resolved hy2.example.com in dns.hosts")
	}
	if _, ok := ss["finalmask"]; !ok {
		t.Fatalf("expected finalmask for salamander obfs")
	}

	// Verify system_proxy disables FakeDNS automatically
	req.TunnelMode = types.TunnelModeSystemProxy
	sysRaw, err := BuildXrayConfig(req)
	if err != nil {
		t.Fatal(err)
	}
	var sysCfg map[string]any
	if err := json.Unmarshal(sysRaw, &sysCfg); err != nil {
		t.Fatal(err)
	}
	if _, hasFake := sysCfg["fakedns"]; hasFake {
		t.Fatalf("system_proxy mode must disable fakedns")
	}
}

func TestLoadMultiOutboundPingConfigHysteriaResolvedIP(t *testing.T) {
	hyNode := json.RawMessage(`{
		"tag": "proxy",
		"protocol": "hysteria",
		"settings": {"version": 2, "address": "hy2.example.com", "port": 20000},
		"streamSettings": {
			"network": "hysteria",
			"security": "tls",
			"hysteriaSettings": {"version": 2, "auth": "secret", "udphop": {"ports": "20000-20010", "interval": 30}},
			"tlsSettings": {"alpn": ["h3"], "allowInsecure": true}
		}
	}`)
	cfg, entries, err := LoadMultiOutboundPingConfig(
		[]types.NodeTarget{{ID: 10, Address: "hy2.example.com", Port: 20000, OutboundJSON: hyNode}},
		map[string][]string{"hy2.example.com": {"9.9.9.9"}},
		"",
		false,
	)
	if err != nil {
		t.Fatalf("LoadMultiOutboundPingConfig failed: %v", err)
	}
	if len(entries) != 1 || cfg == nil || len(cfg.Outbound) != 1 {
		t.Fatalf("expected 1 ping entry/outbound, got entries=%d", len(entries))
	}

	// Verify VLESS WS TLS domain substitution preserves SNI and WS Host
	vlessNode := json.RawMessage(`{
		"tag": "proxy",
		"protocol": "vless",
		"settings": {"vnext": [{"address": "vless.lte.example", "port": 443, "users": [{"id": "11111111-1111-1111-1111-111111111111", "encryption": "none"}]}]},
		"streamSettings": {"network": "ws", "security": "tls", "wsSettings": {"path": "/ws"}}
	}`)
	var vOb map[string]any
	_ = json.Unmarshal(vlessNode, &vOb)
	replaceOutboundHostWithResolvedIP(vOb, map[string][]string{"vless.lte.example": {"198.51.100.7"}}, true)
	ssV := vOb["streamSettings"].(map[string]any)
	if sn := ssV["tlsSettings"].(map[string]any)["serverName"]; sn != "vless.lte.example" {
		t.Fatalf("expected preserved serverName, got %v", sn)
	}
	var hDesktop map[string]any
	_ = json.Unmarshal(hyNode, &hDesktop)
	ensureHysteriaQuicParams(hDesktop, false)
	hSS := hDesktop["streamSettings"].(map[string]any)
	hQP := hSS["finalmask"].(map[string]any)["quicParams"].(map[string]any)
	if hQP["udpHop"] == nil {
		t.Fatalf("expected legacy hysteriaSettings.udphop migrated to finalmask.quicParams.udpHop")
	}
	if _, stillLegacy := hSS["hysteriaSettings"].(map[string]any)["udphop"]; stillLegacy {
		t.Fatalf("expected legacy hysteriaSettings.udphop removed")
	}
	if hQP["keepAlivePeriod"] != 10 {
		t.Fatalf("expected keepAlivePeriod=10, got %v", hQP["keepAlivePeriod"])
	}
	if _, disabled := hQP["disablePathMTUDiscovery"]; disabled {
		t.Fatalf("expected desktop Hysteria2 to keep PMTUD enabled")
	}

	var hMobile map[string]any
	_ = json.Unmarshal(hyNode, &hMobile)
	ensureHysteriaQuicParams(hMobile, true)
	mQP := hMobile["streamSettings"].(map[string]any)["finalmask"].(map[string]any)["quicParams"].(map[string]any)
	if mQP["disablePathMTUDiscovery"] != true {
		t.Fatalf("expected mobile Hysteria2 to set disablePathMTUDiscovery=true")
	}
}

func TestBuildXrayConfigRemoteAndDomesticDoHAndPins(t *testing.T) {
	outbound := json.RawMessage(`{
		"tag": "proxy",
		"protocol": "vless",
		"settings": {
			"vnext": [{
				"address": "1.2.3.4",
				"port": 443,
				"users": [{"id": "11111111-1111-1111-1111-111111111111", "encryption": "none"}]
			}]
		},
		"streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"serverName": "google.com", "fingerprint": "chrome", "publicKey": "n8PWdAz7vVxt426yzLmJM1xBHbSJbXrRIDAzUR9YD14", "shortId": "331415"}}
	}`)

	req := types.StartRequest{
		NodeID:       1,
		TunnelMode:   types.TunnelModeTun,
		OutboundJSON: outbound,
		Routing: types.RoutingConfig{
			GlobalProxy:    true,
			RouteOrder:     "block-direct-proxy",
			DomainStrategy: "IPIfNonMatch",
			Rules: []types.RoutingRule{
				{Type: "domain_suffix", Value: "ru", Action: "direct"},
				{Type: "ip_cidr", Value: "1.1.1.1/32", Action: "direct"},
			},
		},
		DNS: types.DnsConfig{
			RemoteType:     "DoH",
			RemoteDomain:   "https://cloudflare-dns.com/dns-query",
			RemoteIP:       "1.1.1.1",
			DomesticType:   "DoH",
			DomesticDomain: "https://dns10.quad9.net/dns-query",
			DomesticIP:     "149.112.112.10",
			ResolvedHosts: map[string][]string{
				"cloudflare-dns.com": {"203.0.113.99"},
			},
		},
		Advanced: types.AdvancedConfig{Sniffing: true},
	}

	_, rawCfg, err := LoadXrayConfig(req)
	if err != nil {
		t.Fatalf("LoadXrayConfig failed: %v", err)
	}

	var cfg map[string]any
	if err := json.Unmarshal(rawCfg, &cfg); err != nil {
		t.Fatalf("unmarshal generated config: %v", err)
	}

	dnsCfg := cfg["dns"].(map[string]any)
	if dnsCfg["serveStale"] != true || dnsCfg["enableParallelQuery"] != false || dnsCfg["disableFallbackIfMatch"] != true {
		t.Fatalf("expected serveStale=true, enableParallelQuery=false, disableFallbackIfMatch=true, got %+v", dnsCfg)
	}
	servers := dnsCfg["servers"].([]any)
	remoteSrv := servers[0].(map[string]any)
	if remoteSrv["address"] != "https://cloudflare-dns.com/dns-query" || remoteSrv["timeoutMs"].(float64) != 3000 {
		t.Fatalf("expected remote DoH server first with 3000ms timeout, got %+v", servers[0])
	}
	fastDomSrv := servers[1].(map[string]any)
	if fastDomSrv["address"] != "77.88.8.8" || fastDomSrv["timeoutMs"].(float64) != 2000 || fastDomSrv["skipFallback"] != true {
		t.Fatalf("expected fast 77.88.8.8 with skipFallback=true ahead of throttled Quad9, got %+v", servers[1])
	}
	domSrv := servers[2].(map[string]any)
	if domSrv["address"] != "https://dns10.quad9.net/dns-query" || domSrv["skipFallback"] != true {
		t.Fatalf("expected domestic DoH URL with skipFallback=true as fallback, got %+v", domSrv)
	}
	// Verify sniffing routeOnly=true when FakeDNS is off
	socksIn := cfg["inbounds"].([]any)[0].(map[string]any)
	if socksIn["sniffing"].(map[string]any)["routeOnly"] != true {
		t.Fatalf("expected routeOnly=true when FakeDNS is disabled")
	}
	// Verify tuned policy values (512 KB buffer, non-aggressive timeouts)
	lvl0 := cfg["policy"].(map[string]any)["levels"].(map[string]any)["0"].(map[string]any)
	if lvl0["bufferSize"].(float64) != 512 || lvl0["downlinkOnly"].(float64) != 5 {
		t.Fatalf("unexpected tuned policy level 0: %+v", lvl0)
	}
	if cfg["routing"].(map[string]any)["domainMatcher"] != "hybrid" {
		t.Fatalf("expected domainMatcher=hybrid")
	}

	hosts := dnsCfg["hosts"].(map[string]any)
	cfHosts := hosts["cloudflare-dns.com"].([]any)
	if cfHosts[0] != "1.1.1.1" {
		t.Fatalf("expected static cloudflare-dns.com host to resist poisoned ResolvedHosts, got %v", cfHosts)
	}
	q9Hosts := hosts["dns10.quad9.net"].([]any)
	if q9Hosts[0] != "149.112.112.10" {
		t.Fatalf("expected static dns10.quad9.net host 149.112.112.10, got %v", q9Hosts)
	}

	rules := cfg["routing"].(map[string]any)["rules"].([]any)
	var sawRemoteDomain, sawRemoteIP, sawDomesticDomain, sawDomesticIP bool
	for _, item := range rules {
		r := item.(map[string]any)
		tag, _ := r["outboundTag"].(string)
		if doms, ok := r["domain"].([]any); ok && len(doms) == 1 {
			if doms[0] == "full:cloudflare-dns.com" && tag == "proxy" {
				sawRemoteDomain = true
			}
			if doms[0] == "full:dns10.quad9.net" && tag == "direct" {
				sawDomesticDomain = true
			}
			if doms[0] == "domain:ru" {
				if !sawRemoteDomain || !sawRemoteIP || !sawDomesticDomain || !sawDomesticIP {
					t.Fatalf("expected DNS pins before user rules: remoteD=%v remoteIP=%v domD=%v domIP=%v",
						sawRemoteDomain, sawRemoteIP, sawDomesticDomain, sawDomesticIP)
				}
			}
		}
		if ips, ok := r["ip"].([]any); ok && len(ips) == 1 {
			if ips[0] == "1.1.1.1" && tag == "proxy" {
				sawRemoteIP = true
			}
			if ips[0] == "149.112.112.10" && tag == "direct" {
				sawDomesticIP = true
			}
		}
	}
	if !sawRemoteDomain || !sawRemoteIP || !sawDomesticDomain || !sawDomesticIP {
		t.Fatalf("missing expected DNS routing pins: remoteD=%v remoteIP=%v domD=%v domIP=%v",
			sawRemoteDomain, sawRemoteIP, sawDomesticDomain, sawDomesticIP)
	}

	// Verify DoT never emits unsupported tls:// scheme
	dotAddr, _, dotIP := resolveDnsEndpoint("DoT", "tls://dns.quad9.net", "9.9.9.9", "", "77.88.8.8")
	if dotAddr != "9.9.9.9" || dotIP != "9.9.9.9" {
		t.Fatalf("expected DoT fallback to IP 9.9.9.9, got addr=%q ip=%q", dotAddr, dotIP)
	}

	// Verify mismatched default RemoteDNSIP never poisons known DoH hosts (e.g. Yandex DoH)
	yandexDNS := buildDNS(types.DnsConfig{
		RemoteType:     "DoH",
		RemoteDomain:   "https://common.dot.dns.yandex.net/dns-query",
		RemoteIP:       "1.1.1.1",
		DomesticType:   "DoH",
		DomesticDomain: "https://common.dot.dns.yandex.net/dns-query",
		DomesticIP:     "149.112.112.10",
	}, types.RoutingConfig{
		GlobalProxy: true,
		Rules:       []types.RoutingRule{{Type: "domain_suffix", Value: "ru", Action: "direct"}},
	}, "prefer_v4")
	yHosts := yandexDNS["hosts"].(map[string]any)
	yIPs := yHosts["common.dot.dns.yandex.net"].([]string)
	if len(yIPs) == 0 || yIPs[0] != "77.88.8.8" {
		t.Fatalf("expected authoritative Yandex DoH host 77.88.8.8, got %v", yIPs)
	}
	yServers := yandexDNS["servers"].([]any)
	if len(yServers) < 2 || yServers[1].(map[string]any)["address"] != "77.88.8.8" || yServers[1].(map[string]any)["skipFallback"] != true {
		t.Fatalf("expected fast UDP 77.88.8.8 with skipFallback ahead of Yandex DoH, got %+v", yServers)
	}
}

func TestBuildXrayConfigUDPMuxAndFragmentGuardsAndIPv6(t *testing.T) {
	// WireGuard must not receive TCP fragment dialerProxy or mux.
	wgOut := json.RawMessage(`{
		"tag": "proxy",
		"protocol": "wireguard",
		"settings": {"secretKey":"PRIV=","address":["10.0.0.2/32"],"peers":[{"publicKey":"PUB=","endpoint":"1.2.3.4:51820","allowedIPs":["0.0.0.0/0"]}]}
	}`)
	rawWG, err := BuildXrayConfig(types.StartRequest{
		NodeID:       2,
		TunnelMode:   types.TunnelModeTun,
		OutboundJSON: wgOut,
		Routing:      types.RoutingConfig{GlobalProxy: true},
		Advanced: types.AdvancedConfig{
			Fragment: types.FragmentConfig{Enabled: true},
			Mux:      types.MuxConfig{Enabled: true, Concurrency: 8},
			IPv6Mode: "prefer_v4",
		},
	})
	if err != nil {
		t.Fatalf("BuildXrayConfig WG failed: %v", err)
	}
	var wgCfg map[string]any
	_ = json.Unmarshal(rawWG, &wgCfg)
	wgProxy := wgCfg["outbounds"].([]any)[0].(map[string]any)
	if _, hasMux := wgProxy["mux"]; hasMux {
		t.Fatalf("wireguard must not get mux")
	}
	if ss, ok := wgProxy["streamSettings"].(map[string]any); ok {
		if so, ok := ss["sockopt"].(map[string]any); ok {
			if so["dialerProxy"] == "fragment" {
				t.Fatalf("wireguard must not get TCP fragment dialerProxy")
			}
		}
	}
	if qs := wgCfg["dns"].(map[string]any)["queryStrategy"]; qs != "UseIPv4" {
		t.Fatalf("expected UseIPv4 for prefer_v4, got %v", qs)
	}

	// Verify Xray accepts UseIPv4, XHTTP mux guard, and comma-separated DnsHosts
	vlessOut := json.RawMessage(`{
		"tag": "proxy",
		"protocol": "vless",
		"settings": {"vnext": [{"address": "1.2.3.4", "port": 443, "users": [{"id": "11111111-1111-1111-1111-111111111111", "encryption": "none"}]}]},
		"streamSettings": {"network": "xhttp", "security": "none", "xhttpSettings": {"path": "/"}}
	}`)
	_, rawX, err := LoadXrayConfig(types.StartRequest{
		NodeID:       3,
		TunnelMode:   types.TunnelModeTun,
		OutboundJSON: vlessOut,
		Routing:      types.RoutingConfig{GlobalProxy: true},
		DNS:          types.DnsConfig{Hosts: map[string]string{"example.com": "1.1.1.1, 1.0.0.1"}},
		Advanced:     types.AdvancedConfig{Mux: types.MuxConfig{Enabled: true}, IPv6Mode: "prefer_v4"},
	})
	if err != nil {
		t.Fatalf("LoadXrayConfig with UseIPv4v6 + XHTTP failed: %v", err)
	}
	var xCfg map[string]any
	_ = json.Unmarshal(rawX, &xCfg)
	if _, hasMux := xCfg["outbounds"].([]any)[0].(map[string]any)["mux"]; hasMux {
		t.Fatalf("xhttp must not get mux")
	}
	exHosts := xCfg["dns"].(map[string]any)["hosts"].(map[string]any)["example.com"].([]any)
	if len(exHosts) != 2 || exHosts[0] != "1.1.1.1" || exHosts[1] != "1.0.0.1" {
		t.Fatalf("expected comma-separated DnsHosts split into slice, got %v", exHosts)
	}
}

func TestLoadXrayConfigUpgradesHysteriaAndStartsCore(t *testing.T) {
	hyOut := json.RawMessage(`{
		"tag": "proxy",
		"protocol": "hysteria",
		"settings": {"version": 2, "address": "1.2.3.4", "port": 443},
		"streamSettings": {
			"network": "hysteria",
			"security": "tls",
			"hysteriaSettings": {"version": 2, "auth": "secret"},
			"tlsSettings": {"serverName": "hy.example.com", "alpn": ["h3"], "allowInsecure": true}
		}
	}`)
	xrayCfg, _, err := LoadXrayConfig(types.StartRequest{
		NodeID:       99,
		TunnelMode:   types.TunnelModeSystemProxy,
		OutboundJSON: hyOut,
		Routing:      types.RoutingConfig{GlobalProxy: true},
		Advanced:     types.AdvancedConfig{DisableLog: true},
	})
	if err != nil {
		t.Fatalf("LoadXrayConfig for hysteria failed: %v", err)
	}
	inst, err := core.New(xrayCfg)
	if err != nil {
		t.Fatalf("core.New(upgraded hysteria) failed: %v", err)
	}
	_ = inst.Close()
}
