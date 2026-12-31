package singbox

import (
	"encoding/json"
	"fmt"
	"net"
	"runtime"
	"strconv"
	"strings"

	"frieren.vpn/core/types"
)

// BuildConfig converts a FrierenVPN StartRequest (carrying an Xray outbound JSON)
// into a sing-box v1.13+/v1.14+ JSON configuration with TUN + local mixed proxy + Clash API.
func BuildConfig(req types.StartRequest, mixedPort, clashPort int) ([]byte, error) {
	if len(req.FullXrayJSON) > 0 {
		return nil, fmt.Errorf("конфигурация Full Xray JSON поддерживается только в режимах TUN и Xray TUN")
	}
	if mixedPort <= 0 {
		mixedPort = 10809
	}
	proxyOutbound, wgEndpoint, err := convertXrayOutbound(req.OutboundJSON, req.Advanced.AllowInsecure)
	if err != nil {
		return nil, err
	}

	// Pre-resolve proxy server domain into IPv4 when available (preserves TLS/Reality server_name)
	if proxyOutbound != nil {
		if srv, ok := proxyOutbound["server"].(string); ok && srv != "" && net.ParseIP(srv) == nil {
			if ips, found := req.DNS.ResolvedHosts[srv]; found && len(ips) > 0 {
				proxyOutbound["server"] = ips[0]
			}
		}
	}
	if wgEndpoint != nil {
		if peers, ok := wgEndpoint["peers"].([]any); ok && len(peers) > 0 {
			if p0, ok := peers[0].(map[string]any); ok {
				if srv, ok := p0["address"].(string); ok && srv != "" && net.ParseIP(srv) == nil {
					if ips, found := req.DNS.ResolvedHosts[srv]; found && len(ips) > 0 {
						p0["address"] = ips[0]
					}
				}
			}
		}
	}

	ipv6Enabled := strings.EqualFold(req.Advanced.IPv6Mode, "enable")
	dnsStrategy := "ipv4_only"
	if ipv6Enabled {
		dnsStrategy = "prefer_ipv4"
	}

	// DNS servers (sing-box 1.12+/1.14 typed format):
	// Always use reliable UDP:53 for direct (default_domain_resolver) so providers passing
	// DomesticDNSType=DoH + DomesticDNSIP=77.88.8.8 never try HTTPS on port 443 of a UDP-only DNS!
	// For remote DNS routed via "detour": "proxy", UDP:53 to 1.1.1.1 is fast and already encrypted inside the tunnel.
	remoteIP := strings.TrimSpace(req.DNS.RemoteIP)
	if net.ParseIP(remoteIP) == nil {
		remoteIP = "1.1.1.1"
	}
	domesticIP := strings.TrimSpace(req.DNS.DomesticIP)
	if net.ParseIP(domesticIP) == nil {
		domesticIP = "77.88.8.8"
	}
	remoteDNS := map[string]any{
		"tag":         "remote",
		"type":        "udp",
		"server":      remoteIP,
		"server_port": 53,
		"detour":      "proxy",
	}
	directDNS := map[string]any{
		"tag":         "direct",
		"type":        "udp",
		"server":      domesticIP,
		"server_port": 53,
	}

	// TUN inbound: use distinct IPv4 (172.30.0.1/30) and IPv6 (fdfe:dcba:9877::1/126)
	// subnets to avoid Windows NDIS/NetIO collisions with FrierenTUN (172.29.0.1/30, 9876::1)
	// and FrierenXrayTUN (172.29.1.1/30, 9878::1).
	tunAddrs := []string{"172.30.0.1/30", "fdfe:dcba:9877::1/126"}
	mtu := req.Tun.MTU
	if mtu < 1280 || mtu > 9000 {
		mtu = 1400
	}
	tunInbound := map[string]any{
		"type":                  "tun",
		"tag":                   "tun-in",
		"address":               tunAddrs,
		"mtu":                   mtu,
		"auto_route":            true,
		"strict_route":          true,
		"route_exclude_address": []string{domesticIP + "/32"},
		"stack":                 "mixed",
	}
	if runtime.GOOS != "darwin" {
		tunInbound["interface_name"] = "FrierenSingBox"
	}

	mixedInbound := map[string]any{
		"type":        "mixed",
		"tag":         "mixed-in",
		"listen":      "127.0.0.1",
		"listen_port": mixedPort,
	}
	if req.Advanced.LanSharing {
		mixedInbound["listen"] = "0.0.0.0"
	}

	// Route rules (sing-box 1.12+/1.14 action syntax)
	routeRules := []map[string]any{
		{"action": "sniff"},
		{"protocol": "dns", "action": "hijack-dns"},
		{"ip_is_private": true, "outbound": "direct"},
	}
	if !ipv6Enabled {
		routeRules = append(routeRules, map[string]any{
			"ip_version": 6,
			"action":     "reject",
		})
	}

	// Per-App split tunneling via native sing-box process_name rules (Desktop)
	needFindProcess := false
	perAppMode := strings.ToLower(strings.TrimSpace(req.PerApp.Mode))
	if (perAppMode == "allow" || perAppMode == "bypass") && len(req.PerApp.Identifiers) > 0 {
		var procs []string
		for _, id := range req.PerApp.Identifiers {
			if p := strings.TrimSpace(id); p != "" {
				procs = append(procs, p)
			}
		}
		if len(procs) > 0 {
			needFindProcess = true
			if perAppMode == "bypass" {
				routeRules = append(routeRules, map[string]any{
					"process_name": procs,
					"outbound":     "direct",
				})
			} else {
				routeRules = append(routeRules, map[string]any{
					"process_name": procs,
					"outbound":     "proxy",
				})
			}
		}
	}

	// Always apply routing rules (even when GlobalProxy == true, matching Xray configbuilder!)
	var directRuSuffixes bool
	var directDnsDomains []string
	var directDnsSuffixes []string
	orderedRules := orderRulesByRouteOrder(req.Routing.Rules, req.Routing.RouteOrder)
	for _, r := range orderedRules {
		rule := convertRoutingRule(r, &directRuSuffixes, &directDnsDomains, &directDnsSuffixes)
		if rule != nil {
			routeRules = append(routeRules, rule)
		}
	}
	if directRuSuffixes {
		ruSuffixes := []string{".ru", ".xn--p1ai", ".su", ".by"}
		routeRules = append(routeRules, map[string]any{
			"domain_suffix": ruSuffixes,
			"outbound":      "direct",
		})
		directDnsSuffixes = append(directDnsSuffixes, ruSuffixes...)
	}

	dnsRules := []map[string]any{}
	if len(directDnsDomains) > 0 {
		dnsRules = append(dnsRules, map[string]any{
			"domain": directDnsDomains,
			"server": "direct",
		})
	}
	if len(directDnsSuffixes) > 0 {
		dnsRules = append(dnsRules, map[string]any{
			"domain_suffix": directDnsSuffixes,
			"server":        "direct",
		})
	}

	routeFinal := "proxy"
	if !req.Routing.GlobalProxy || (perAppMode == "allow" && needFindProcess) {
		routeFinal = "direct"
	}

	logLevel := "info"
	if req.Advanced.DisableLog {
		logLevel = "error"
	}

	outbounds := []any{
		map[string]any{
			"type": "direct",
			"tag":  "direct",
		},
	}
	if proxyOutbound != nil {
		outbounds = append([]any{proxyOutbound}, outbounds...)
	}

	routeCfg := map[string]any{
		"auto_detect_interface":   true,
		"default_domain_resolver": "direct",
		"final":                   routeFinal,
		"rules":                   routeRules,
	}
	if needFindProcess {
		routeCfg["find_process"] = true
	}

	cfg := map[string]any{
		"log": map[string]any{
			"level":     logLevel,
			"timestamp": false,
		},
		"dns": map[string]any{
			"servers":  []any{remoteDNS, directDNS},
			"rules":    dnsRules,
			"final":    "remote",
			"strategy": dnsStrategy,
		},
		"inbounds": []any{
			tunInbound,
			mixedInbound,
		},
		"outbounds": outbounds,
		"route":     routeCfg,
	}

	if wgEndpoint != nil {
		cfg["endpoints"] = []any{wgEndpoint}
	}

	if clashPort > 0 {
		cfg["experimental"] = map[string]any{
			"clash_api": map[string]any{
				"external_controller": fmt.Sprintf("127.0.0.1:%d", clashPort),
			},
		}
	}

	return json.MarshalIndent(cfg, "", "  ")
}

func orderRulesByRouteOrder(rules []types.RoutingRule, routeOrder string) []types.RoutingRule {
	if len(rules) <= 1 || strings.TrimSpace(routeOrder) == "" {
		return rules
	}
	parts := strings.Split(strings.ToLower(strings.TrimSpace(routeOrder)), "-")
	rank := map[string]int{}
	idx := 0
	for _, p := range parts {
		p = strings.TrimSpace(p)
		if p == "block" || p == "proxy" || p == "direct" {
			if _, exists := rank[p]; !exists {
				rank[p] = idx
				idx++
			}
		}
	}
	if len(rank) == 0 {
		return rules
	}
	buckets := make([][]types.RoutingRule, idx+1)
	for _, rule := range rules {
		act := strings.ToLower(strings.TrimSpace(rule.Action))
		if act == "" {
			act = "proxy"
		}
		if r, ok := rank[act]; ok {
			buckets[r] = append(buckets[r], rule)
		} else {
			buckets[idx] = append(buckets[idx], rule)
		}
	}
	out := make([]types.RoutingRule, 0, len(rules))
	for _, b := range buckets {
		out = append(out, b...)
	}
	return out
}

func convertRoutingRule(
	r types.RoutingRule,
	directRuSuffixes *bool,
	directDnsDomains *[]string,
	directDnsSuffixes *[]string,
) map[string]any {
	val := strings.TrimSpace(r.Value)
	if val == "" {
		return nil
	}
	action := strings.ToLower(strings.TrimSpace(r.Action))
	kind := strings.ToLower(strings.TrimSpace(r.Type))

	if kind == "geosite" || kind == "geoip" {
		low := strings.ToLower(val)
		if action == "direct" && (low == "ru" || low == "category-ru" || low == "geoip:ru" || low == "geosite:category-ru") {
			*directRuSuffixes = true
		}
		return nil
	}

	rule := map[string]any{}
	switch kind {
	case "domain":
		if strings.HasPrefix(val, "full:") {
			d := strings.TrimPrefix(val, "full:")
			rule["domain"] = []string{d}
			if action == "direct" {
				*directDnsDomains = append(*directDnsDomains, d)
			}
		} else if strings.HasPrefix(val, "regexp:") {
			rule["domain_regex"] = []string{strings.TrimPrefix(val, "regexp:")}
		} else if strings.HasPrefix(val, "keyword:") {
			rule["domain_keyword"] = []string{strings.TrimPrefix(val, "keyword:")}
		} else if strings.HasPrefix(val, "domain:") {
			d := strings.TrimPrefix(val, "domain:")
			rule["domain_suffix"] = []string{d}
			if action == "direct" {
				*directDnsSuffixes = append(*directDnsSuffixes, d)
			}
		} else {
			// Exact domain match (routing.go strips full: prefix for Type: "domain")
			rule["domain"] = []string{val}
			if action == "direct" {
				*directDnsDomains = append(*directDnsDomains, val)
			}
		}
	case "domain_suffix":
		rule["domain_suffix"] = []string{val}
		if action == "direct" {
			*directDnsSuffixes = append(*directDnsSuffixes, val)
		}
	case "domain_keyword":
		rule["domain_keyword"] = []string{val}
	case "domain_regex":
		rule["domain_regex"] = []string{val}
	case "ip_cidr":
		if _, _, err := net.ParseCIDR(val); err == nil {
			rule["ip_cidr"] = []string{val}
		} else if ip := net.ParseIP(val); ip != nil {
			if ip.To4() != nil {
				rule["ip_cidr"] = []string{val + "/32"}
			} else {
				rule["ip_cidr"] = []string{val + "/128"}
			}
		} else {
			return nil
		}
	default:
		return nil
	}

	switch action {
	case "block":
		rule["action"] = "reject"
	case "direct":
		rule["outbound"] = "direct"
	case "proxy":
		rule["outbound"] = "proxy"
	default:
		return nil
	}
	return rule
}

func convertXrayOutbound(raw json.RawMessage, globalAllowInsecure bool) (outbound map[string]any, endpoint map[string]any, err error) {
	if len(raw) == 0 {
		return nil, nil, fmt.Errorf("пустая конфигурация сервера")
	}
	var ob map[string]any
	if err := json.Unmarshal(raw, &ob); err != nil {
		return nil, nil, fmt.Errorf("ошибка разбора outbound JSON: %w", err)
	}

	proto := strings.ToLower(strVal(ob["protocol"]))
	settings, _ := ob["settings"].(map[string]any)
	stream, _ := ob["streamSettings"].(map[string]any)

	switch proto {
	case "vless":
		o, e := convertVLESS(settings, stream, globalAllowInsecure)
		return o, nil, e
	case "hysteria", "hysteria2":
		o, e := convertHysteria2(settings, stream, globalAllowInsecure)
		return o, nil, e
	case "vmess":
		o, e := convertVMess(settings, stream, globalAllowInsecure)
		return o, nil, e
	case "trojan":
		o, e := convertTrojan(settings, stream, globalAllowInsecure)
		return o, nil, e
	case "shadowsocks":
		o, e := convertShadowsocks(settings)
		return o, nil, e
	case "wireguard":
		ep, e := convertWireGuardEndpoint(settings)
		return nil, ep, e
	case "socks":
		o, e := convertSocksHTTP("socks", settings)
		return o, nil, e
	case "http":
		o, e := convertSocksHTTP("http", settings)
		return o, nil, e
	default:
		return nil, nil, fmt.Errorf("протокол %q пока не поддерживается в режиме Sing-box (используйте TUN или Xray TUN)", proto)
	}
}

func convertVLESS(settings, stream map[string]any, globalAllowInsecure bool) (map[string]any, error) {
	vnext := firstMap(settings, "vnext")
	if vnext == nil {
		return nil, fmt.Errorf("VLESS: отсутствует блок vnext")
	}
	user := firstMap(vnext, "users")
	if user == nil {
		return nil, fmt.Errorf("VLESS: отсутствует блок users")
	}
	if enc := strVal(user["encryption"]); enc != "" && !strings.EqualFold(enc, "none") {
		return nil, fmt.Errorf("VLESS encryption (%s) не поддерживается в Sing-box — выберите TUN или Xray TUN", enc)
	}

	out := map[string]any{
		"type":            "vless",
		"tag":             "proxy",
		"server":          strVal(vnext["address"]),
		"server_port":     intVal(vnext["port"]),
		"uuid":            strVal(user["id"]),
		"packet_encoding": "xudp",
	}
	if flow := strVal(user["flow"]); flow != "" {
		out["flow"] = flow
	}
	if err := applyStreamSettings(out, stream, globalAllowInsecure); err != nil {
		return nil, err
	}
	return out, nil
}

func convertHysteria2(settings, stream map[string]any, globalAllowInsecure bool) (map[string]any, error) {
	server := strVal(settings["address"])
	port := intVal(settings["port"])
	password := ""

	if stream != nil {
		if hy, ok := stream["hysteriaSettings"].(map[string]any); ok {
			password = strVal(hy["auth"])
		}
	}
	if password == "" {
		password = strVal(settings["password"])
	}
	if password == "" {
		password = strVal(settings["auth"])
	}
	if server == "" {
		return nil, fmt.Errorf("Hysteria2: не указан адрес сервера")
	}

	out := map[string]any{
		"type":     "hysteria2",
		"tag":      "proxy",
		"server":   server,
		"password": password,
	}

	var serverPorts []string
	var hopInterval string

	// Check salamander obfs, udphop, and brutal speeds inside streamSettings.finalmask
	if stream != nil {
		if fm, ok := stream["finalmask"].(map[string]any); ok {
			if udpList, ok := fm["udp"].([]any); ok {
				for _, item := range udpList {
					m, ok := item.(map[string]any)
					if !ok {
						continue
					}
					if strings.EqualFold(strVal(m["type"]), "salamander") {
						if s, ok := m["settings"].(map[string]any); ok {
							if pwd := strVal(s["password"]); pwd != "" {
								out["obfs"] = map[string]any{
									"type":     "salamander",
									"password": pwd,
								}
							}
						}
					}
				}
			}
			if qp, ok := fm["quicParams"].(map[string]any); ok {
				if upMbps := parseMbps(qp["brutalUp"]); upMbps > 0 {
					out["up_mbps"] = upMbps
				}
				if downMbps := parseMbps(qp["brutalDown"]); downMbps > 0 {
					out["down_mbps"] = downMbps
				}
				if uh, ok := qp["udpHop"].(map[string]any); ok {
					if rawPorts := strVal(uh["ports"]); rawPorts != "" {
						for _, seg := range strings.Split(rawPorts, ",") {
							seg = strings.TrimSpace(seg)
							if seg == "" {
								continue
							}
							serverPorts = append(serverPorts, strings.ReplaceAll(seg, "-", ":"))
						}
					}
					if iv := strVal(uh["interval"]); iv != "" {
						if _, err := strconv.Atoi(iv); err == nil {
							hopInterval = iv + "s"
						} else {
							hopInterval = iv
						}
					}
				}
			}
		}
	}

	// Legacy settings fallback for obfs
	if _, hasObfs := out["obfs"]; !hasObfs {
		if obfsType := strVal(settings["obfs"]); strings.EqualFold(obfsType, "salamander") {
			if pwd := strVal(settings["obfs_pwd"]); pwd != "" {
				out["obfs"] = map[string]any{
					"type":     "salamander",
					"password": pwd,
				}
			}
		}
	}

	if len(serverPorts) > 0 {
		out["server_ports"] = serverPorts
		if hopInterval != "" {
			out["hop_interval"] = hopInterval
		}
	} else {
		if port <= 0 {
			return nil, fmt.Errorf("Hysteria2: не указан порт сервера")
		}
		out["server_port"] = port
	}

	tlsObj := map[string]any{
		"enabled": true,
		"alpn":    []string{"h3"},
	}
	insecure := globalAllowInsecure || boolVal(settings["insecure"])
	if sni := strVal(settings["sni"]); sni != "" {
		tlsObj["server_name"] = sni
	}
	if stream != nil {
		if ts, ok := stream["tlsSettings"].(map[string]any); ok {
			if sni := strVal(ts["serverName"]); sni != "" {
				tlsObj["server_name"] = sni
			}
			if boolVal(ts["allowInsecure"]) {
				insecure = true
			}
			if alpn := strSlice(ts["alpn"]); len(alpn) > 0 {
				tlsObj["alpn"] = alpn
			}
		}
	}
	if insecure {
		tlsObj["insecure"] = true
	}
	out["tls"] = tlsObj
	return out, nil
}

func parseMbps(v any) int {
	switch x := v.(type) {
	case float64:
		if x > 100000 {
			return int(x / 125000) // bytes/s -> Mbps
		}
		return int(x)
	case int:
		return x
	case string:
		s := strings.ToLower(strings.TrimSpace(x))
		s = strings.TrimSuffix(s, "mbps")
		s = strings.TrimSuffix(s, "mb/s")
		s = strings.TrimSpace(s)
		n, _ := strconv.Atoi(s)
		return n
	default:
		return 0
	}
}

func convertVMess(settings, stream map[string]any, globalAllowInsecure bool) (map[string]any, error) {
	vnext := firstMap(settings, "vnext")
	if vnext == nil {
		return nil, fmt.Errorf("VMess: отсутствует блок vnext")
	}
	user := firstMap(vnext, "users")
	if user == nil {
		return nil, fmt.Errorf("VMess: отсутствует блок users")
	}
	sec := strVal(user["security"])
	if sec == "" {
		sec = "auto"
	}
	out := map[string]any{
		"type":        "vmess",
		"tag":         "proxy",
		"server":      strVal(vnext["address"]),
		"server_port": intVal(vnext["port"]),
		"uuid":        strVal(user["id"]),
		"security":    sec,
		"alter_id":    intVal(user["alterId"]),
	}
	if err := applyStreamSettings(out, stream, globalAllowInsecure); err != nil {
		return nil, err
	}
	return out, nil
}

func convertTrojan(settings, stream map[string]any, globalAllowInsecure bool) (map[string]any, error) {
	srv := firstMap(settings, "servers")
	if srv == nil {
		return nil, fmt.Errorf("Trojan: отсутствует блок servers")
	}
	out := map[string]any{
		"type":        "trojan",
		"tag":         "proxy",
		"server":      strVal(srv["address"]),
		"server_port": intVal(srv["port"]),
		"password":    strVal(srv["password"]),
	}
	if err := applyStreamSettings(out, stream, globalAllowInsecure); err != nil {
		return nil, err
	}
	return out, nil
}

func convertShadowsocks(settings map[string]any) (map[string]any, error) {
	srv := firstMap(settings, "servers")
	if srv == nil {
		return nil, fmt.Errorf("Shadowsocks: отсутствует блок servers")
	}
	return map[string]any{
		"type":        "shadowsocks",
		"tag":         "proxy",
		"server":      strVal(srv["address"]),
		"server_port": intVal(srv["port"]),
		"method":      strVal(srv["method"]),
		"password":    strVal(srv["password"]),
	}, nil
}

// convertWireGuardEndpoint emits sing-box v1.13+/v1.14 root "endpoints" format
// (legacy outbounds[].type = "wireguard" was removed in sing-box 1.13).
func convertWireGuardEndpoint(settings map[string]any) (map[string]any, error) {
	peer := firstMap(settings, "peers")
	if peer == nil {
		return nil, fmt.Errorf("WireGuard: отсутствует блок peers")
	}
	endpoint := strVal(peer["endpoint"])
	host, portStr, err := net.SplitHostPort(endpoint)
	if err != nil {
		return nil, fmt.Errorf("WireGuard: некорректный endpoint %q", endpoint)
	}
	port, _ := strconv.Atoi(portStr)
	peerObj := map[string]any{
		"address":     host,
		"port":        port,
		"public_key":  strVal(peer["publicKey"]),
		"allowed_ips": []string{"0.0.0.0/0", "::/0"},
	}
	if psk := strVal(peer["preSharedKey"]); psk != "" {
		peerObj["pre_shared_key"] = psk
	}
	if res, ok := settings["reserved"].([]any); ok && len(res) > 0 {
		peerObj["reserved"] = res
	}
	ep := map[string]any{
		"type":        "wireguard",
		"tag":         "proxy",
		"address":     strSlice(settings["address"]),
		"private_key": strVal(settings["secretKey"]),
		"peers":       []any{peerObj},
	}
	if mtu := intVal(settings["mtu"]); mtu > 0 {
		ep["mtu"] = mtu
	}
	return ep, nil
}

func convertSocksHTTP(kind string, settings map[string]any) (map[string]any, error) {
	srv := firstMap(settings, "servers")
	if srv == nil {
		return nil, fmt.Errorf("%s: отсутствует блок servers", kind)
	}
	out := map[string]any{
		"type":        kind,
		"tag":         "proxy",
		"server":      strVal(srv["address"]),
		"server_port": intVal(srv["port"]),
	}
	if u := firstMap(srv, "users"); u != nil {
		if user := strVal(u["user"]); user != "" {
			out["username"] = user
			out["password"] = strVal(u["pass"])
		}
	}
	return out, nil
}

func applyStreamSettings(out, stream map[string]any, globalAllowInsecure bool) error {
	if stream == nil {
		return nil
	}
	security := strings.ToLower(strVal(stream["security"]))
	switch security {
	case "tls":
		ts, _ := stream["tlsSettings"].(map[string]any)
		tlsObj := map[string]any{"enabled": true}
		if ts != nil {
			if sni := strVal(ts["serverName"]); sni != "" {
				tlsObj["server_name"] = sni
			}
			if boolVal(ts["allowInsecure"]) || globalAllowInsecure {
				tlsObj["insecure"] = true
			}
			if alpn := strSlice(ts["alpn"]); len(alpn) > 0 {
				tlsObj["alpn"] = alpn
			}
			if fp := strVal(ts["fingerprint"]); fp != "" {
				tlsObj["utls"] = map[string]any{
					"enabled":     true,
					"fingerprint": fp,
				}
			}
		} else if globalAllowInsecure {
			tlsObj["insecure"] = true
		}
		out["tls"] = tlsObj
	case "reality":
		rs, _ := stream["realitySettings"].(map[string]any)
		if rs == nil {
			return fmt.Errorf("Reality: отсутствует блок realitySettings")
		}
		fp := strVal(rs["fingerprint"])
		if fp == "" {
			fp = "chrome"
		}
		tlsObj := map[string]any{
			"enabled":     true,
			"server_name": strVal(rs["serverName"]),
			"utls": map[string]any{
				"enabled":     true,
				"fingerprint": fp,
			},
			"reality": map[string]any{
				"enabled":    true,
				"public_key": strVal(rs["publicKey"]),
				"short_id":   strVal(rs["shortId"]),
			},
		}
		out["tls"] = tlsObj
	}

	network := strings.ToLower(strVal(stream["network"]))
	switch network {
	case "", "tcp", "raw":
		// Plain TCP
	case "ws":
		ws, _ := stream["wsSettings"].(map[string]any)
		tr := map[string]any{"type": "ws"}
		if ws != nil {
			if p := strVal(ws["path"]); p != "" {
				tr["path"] = p
			}
			if h, ok := ws["headers"].(map[string]any); ok && len(h) > 0 {
				tr["headers"] = h
			}
			if host := strVal(ws["host"]); host != "" {
				hdrs, _ := tr["headers"].(map[string]any)
				if hdrs == nil {
					hdrs = map[string]any{}
				}
				hdrs["Host"] = host
				tr["headers"] = hdrs
			}
		}
		out["transport"] = tr
	case "grpc":
		gs, _ := stream["grpcSettings"].(map[string]any)
		tr := map[string]any{"type": "grpc"}
		if gs != nil {
			if sn := strVal(gs["serviceName"]); sn != "" {
				tr["service_name"] = sn
			}
		}
		out["transport"] = tr
	case "httpupgrade":
		hs, _ := stream["httpupgradeSettings"].(map[string]any)
		tr := map[string]any{"type": "httpupgrade"}
		if hs != nil {
			if p := strVal(hs["path"]); p != "" {
				tr["path"] = p
			}
			if host := strVal(hs["host"]); host != "" {
				tr["host"] = host
			}
		}
		out["transport"] = tr
	case "http", "h2":
		hs, _ := stream["httpSettings"].(map[string]any)
		tr := map[string]any{"type": "http"}
		if hs != nil {
			if p := strVal(hs["path"]); p != "" {
				tr["path"] = p
			}
			if hosts := strSlice(hs["host"]); len(hosts) > 0 {
				tr["host"] = hosts
			}
		}
		out["transport"] = tr
	case "xhttp", "splithttp", "kcp", "quic":
		return fmt.Errorf("транспорт %s не поддерживается движком Sing-box — переключитесь на TUN или Xray TUN", strings.ToUpper(network))
	}
	return nil
}

func firstMap(parent map[string]any, key string) map[string]any {
	if parent == nil {
		return nil
	}
	arr, ok := parent[key].([]any)
	if !ok || len(arr) == 0 {
		return nil
	}
	m, _ := arr[0].(map[string]any)
	return m
}

func strVal(v any) string {
	s, _ := v.(string)
	return strings.TrimSpace(s)
}

func intVal(v any) int {
	switch x := v.(type) {
	case float64:
		return int(x)
	case int:
		return x
	case int64:
		return int(x)
	case string:
		n, _ := strconv.Atoi(strings.TrimSpace(x))
		return n
	default:
		return 0
	}
}

func boolVal(v any) bool {
	b, _ := v.(bool)
	return b
}

func strSlice(v any) []string {
	arr, ok := v.([]any)
	if !ok {
		return nil
	}
	out := make([]string, 0, len(arr))
	for _, it := range arr {
		if s := strVal(it); s != "" {
			out = append(out, s)
		}
	}
	return out
}
