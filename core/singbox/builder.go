package singbox

import (
	"encoding/json"
	"fmt"
	"net"
	"net/url"
	"runtime"
	"strconv"
	"strings"

	"frieren.vpn/core/types"
)

// BuildConfig converts a FrierenVPN StartRequest (carrying an Xray outbound JSON)
// into a sing-box v1.12+/v1.14+ JSON configuration with TUN + local mixed proxy + Clash API.
func BuildConfig(req types.StartRequest, mixedPort, clashPort int) ([]byte, error) {
	if mixedPort <= 0 {
		mixedPort = 10809
	}
	proxyOutbound, err := convertXrayOutbound(req.OutboundJSON, req.Advanced.AllowInsecure)
	if err != nil {
		return nil, err
	}

	ipv6Enabled := strings.EqualFold(req.Advanced.IPv6Mode, "enable")
	dnsStrategy := "ipv4_only"
	if ipv6Enabled {
		dnsStrategy = "prefer_ipv4"
	}

	// DNS servers (sing-box 1.12+ typed format)
	remoteHost := strings.TrimSpace(req.DNS.RemoteIP)
	if net.ParseIP(remoteHost) == nil {
		remoteHost = "1.1.1.1"
	}
	domesticHost := strings.TrimSpace(req.DNS.DomesticIP)
	if net.ParseIP(domesticHost) == nil {
		domesticHost = "77.88.8.8"
	}

	remoteDNS := map[string]any{
		"tag":    "remote",
		"type":   "https",
		"server": remoteHost,
		"detour": "proxy",
	}
	if strings.EqualFold(req.DNS.RemoteType, "DoU") {
		remoteDNS["type"] = "udp"
	} else if req.DNS.RemoteDomain != "" {
		if u, uErr := url.Parse(req.DNS.RemoteDomain); uErr == nil && u.Path != "" && u.Path != "/" {
			remoteDNS["path"] = u.Path
		}
	}

	directDNS := map[string]any{
		"tag":    "direct",
		"type":   "udp",
		"server": domesticHost,
	}

	// TUN inbound
	tunAddrs := []string{"172.29.0.1/30"}
	if ipv6Enabled {
		tunAddrs = append(tunAddrs, "fdfe:dcba:9876::1/126")
	}
	mtu := req.Tun.MTU
	if mtu < 1280 || mtu > 9000 {
		mtu = 1400
	}
	tunInbound := map[string]any{
		"type":         "tun",
		"tag":          "tun-in",
		"address":      tunAddrs,
		"mtu":          mtu,
		"auto_route":   true,
		"strict_route": true,
		"stack":        "mixed",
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

	// Route rules (sing-box 1.12+ action syntax)
	routeRules := []map[string]any{
		{"action": "sniff"},
		{"protocol": "dns", "action": "hijack-dns"},
		{"ip_is_private": true, "outbound": "direct"},
	}

	var directRuSuffixes bool
	if !req.Routing.GlobalProxy {
		for _, r := range req.Routing.Rules {
			rule := convertRoutingRule(r, &directRuSuffixes)
			if rule != nil {
				routeRules = append(routeRules, rule)
			}
		}
		if directRuSuffixes {
			routeRules = append(routeRules, map[string]any{
				"domain_suffix": []string{".ru", ".xn--p1ai", ".su", ".by"},
				"outbound":      "direct",
			})
		}
	}

	dnsRules := []map[string]any{}
	if directRuSuffixes {
		dnsRules = append(dnsRules, map[string]any{
			"domain_suffix": []string{".ru", ".xn--p1ai", ".su", ".by"},
			"server":        "direct",
		})
	}

	logLevel := "info"
	if req.Advanced.DisableLog {
		logLevel = "error"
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
		"outbounds": []any{
			proxyOutbound,
			map[string]any{
				"type": "direct",
				"tag":  "direct",
			},
		},
		"route": map[string]any{
			"auto_detect_interface":   true,
			"default_domain_resolver": "direct",
			"final":                   "proxy",
			"rules":                   routeRules,
		},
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

func convertRoutingRule(r types.RoutingRule, directRuSuffixes *bool) map[string]any {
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
			rule["domain"] = []string{strings.TrimPrefix(val, "full:")}
		} else if strings.HasPrefix(val, "regexp:") {
			rule["domain_regex"] = []string{strings.TrimPrefix(val, "regexp:")}
		} else if strings.HasPrefix(val, "keyword:") {
			rule["domain_keyword"] = []string{strings.TrimPrefix(val, "keyword:")}
		} else {
			rule["domain_suffix"] = []string{strings.TrimPrefix(val, "domain:")}
		}
	case "domain_suffix":
		rule["domain_suffix"] = []string{val}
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

func convertXrayOutbound(raw json.RawMessage, globalAllowInsecure bool) (map[string]any, error) {
	if len(raw) == 0 {
		return nil, fmt.Errorf("пустая конфигурация сервера")
	}
	var ob map[string]any
	if err := json.Unmarshal(raw, &ob); err != nil {
		return nil, fmt.Errorf("ошибка разбора outbound JSON: %w", err)
	}

	proto := strings.ToLower(strVal(ob["protocol"]))
	settings, _ := ob["settings"].(map[string]any)
	stream, _ := ob["streamSettings"].(map[string]any)

	switch proto {
	case "vless":
		return convertVLESS(settings, stream, globalAllowInsecure)
	case "hysteria", "hysteria2":
		return convertHysteria2(settings, stream, globalAllowInsecure)
	case "vmess":
		return convertVMess(settings, stream, globalAllowInsecure)
	case "trojan":
		return convertTrojan(settings, stream, globalAllowInsecure)
	case "shadowsocks":
		return convertShadowsocks(settings)
	case "wireguard":
		return convertWireGuard(settings)
	case "socks":
		return convertSocksHTTP("socks", settings)
	case "http":
		return convertSocksHTTP("http", settings)
	default:
		return nil, fmt.Errorf("протокол %q пока не поддерживается в режиме Sing-box (используйте TUN или Xray TUN)", proto)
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
	if server == "" || port <= 0 {
		return nil, fmt.Errorf("Hysteria2: не указан адрес или порт сервера")
	}

	out := map[string]any{
		"type":        "hysteria2",
		"tag":         "proxy",
		"server":      server,
		"server_port": port,
		"password":    password,
	}

	// Check salamander obfs and udphop inside streamSettings.finalmask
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
		}
	}

	tlsObj := map[string]any{
		"enabled": true,
		"alpn":    []string{"h3"},
	}
	if stream != nil {
		if ts, ok := stream["tlsSettings"].(map[string]any); ok {
			if sni := strVal(ts["serverName"]); sni != "" {
				tlsObj["server_name"] = sni
			}
			if boolVal(ts["allowInsecure"]) || globalAllowInsecure {
				tlsObj["insecure"] = true
			}
			if alpn := strSlice(ts["alpn"]); len(alpn) > 0 {
				tlsObj["alpn"] = alpn
			}
		}
	} else if globalAllowInsecure {
		tlsObj["insecure"] = true
	}
	out["tls"] = tlsObj
	return out, nil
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

func convertWireGuard(settings map[string]any) (map[string]any, error) {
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
	out := map[string]any{
		"type":            "wireguard",
		"tag":             "proxy",
		"server":          host,
		"server_port":     port,
		"private_key":     strVal(settings["secretKey"]),
		"peer_public_key": strVal(peer["publicKey"]),
		"local_address":   strSlice(settings["address"]),
	}
	if mtu := intVal(settings["mtu"]); mtu > 0 {
		out["mtu"] = mtu
	}
	return out, nil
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
	case "xhttp", "splithttp":
		return fmt.Errorf("транспорт XHTTP не поддерживается движком Sing-box — переключитесь на TUN или Xray TUN")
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
