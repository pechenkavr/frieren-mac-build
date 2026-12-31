package parser

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"strconv"
	"strings"

	"frieren.vpn/core/crypto"
	"frieren.vpn/core/types"
	"gopkg.in/yaml.v2"
)

// ParseInput inspects raw text, deep-links, URIs, or JSON and classifies them for the client.
func ParseInput(raw string, localHWID string) types.ParseResult {
	input := strings.TrimSpace(strings.TrimPrefix(raw, "\uFEFF"))
	if input == "" {
		return types.ParseResult{
			Type:         "error",
			ErrorCode:    "EMPTY_INPUT",
			ErrorMessage: "Пустой ввод",
		}
	}

	// 1. Handle encrypted links (frierenvpn://crypt1/ or unsupported happ://crypt*)
	lower := strings.ToLower(input)
	if strings.HasPrefix(lower, "frierenvpn://crypt") || strings.HasPrefix(lower, "happ://crypt") {
		decrypted, err := crypto.DecryptLink(input, localHWID)
		if err != nil {
			code := "INVALID_CRYPT"
			if errors.Is(err, crypto.ErrUnsupportedHappCrypt) {
				code = "UNSUPPORTED_CRYPT"
			} else if errors.Is(err, crypto.ErrHWIDMismatch) {
				code = "HWID_MISMATCH"
			}
			return types.ParseResult{
				Type:         "error",
				ErrorCode:    code,
				ErrorMessage: err.Error(),
			}
		}
		input = strings.TrimSpace(decrypted)
		lower = strings.ToLower(input)
	}

	// 2. Deep-links: routing/add, routing/onadd, per-app, add, import, sub, ssconf, clash, sing-box
	if strings.HasPrefix(lower, "sub://") {
		b64 := strings.TrimSpace(input[len("sub://"):])
		if fragIdx := strings.Index(b64, "#"); fragIdx != -1 {
			b64 = b64[:fragIdx]
		}
		if decoded, err := decodeBase64Flexible(b64); err == nil {
			if target := strings.TrimSpace(string(decoded)); target != "" {
				return ParseInput(target, localHWID)
			}
		}
	}
	if strings.HasPrefix(lower, "ssconf://") {
		rest := input[len("ssconf://"):]
		return ParseInput("https://"+rest, localHWID)
	}
	if strings.HasPrefix(lower, "clash://") || strings.HasPrefix(lower, "sing-box://") || strings.HasPrefix(lower, "singbox://") {
		if u, err := url.Parse(input); err == nil {
			if target := strings.TrimSpace(u.Query().Get("url")); target != "" {
				return ParseInput(target, localHWID)
			}
		}
	}

	for _, scheme := range []string{"frierenvpn://", "happ://", "incy://", "v2raytun://", "v2rayng://", "streisand://", "karing://"} {
		if strings.HasPrefix(lower, scheme+"routing/onadd/") {
			b64 := input[len(scheme+"routing/onadd/"):]
			return parseRoutingDeeplink(b64, true)
		}
		if strings.HasPrefix(lower, scheme+"routing/add/") {
			b64 := input[len(scheme+"routing/add/"):]
			return parseRoutingDeeplink(b64, false)
		}
		if strings.HasPrefix(lower, scheme+"per-app/") {
			rest := input[len(scheme+"per-app/"):]
			return parsePerAppDeeplink(rest)
		}
		for _, action := range []string{"add/", "import/"} {
			if strings.HasPrefix(lower, scheme+action) {
				input = strings.TrimSpace(input[len(scheme+action):])
				if unesc, err := url.QueryUnescape(input); err == nil && (strings.HasPrefix(strings.ToLower(unesc), "http") || strings.Contains(unesc, "://")) {
					input = unesc
				}
				lower = strings.ToLower(input)
				break
			}
		}
		if strings.HasPrefix(lower, scheme+"install-config") {
			if u, err := url.Parse(input); err == nil {
				if target := strings.TrimSpace(u.Query().Get("url")); target != "" {
					return ParseInput(target, localHWID)
				}
			}
		}
	}

	// 3. Subscription HTTP/HTTPS URL
	if strings.HasPrefix(lower, "http://") || strings.HasPrefix(lower, "https://") {
		if err := crypto.VerifyLinkHWID(input, localHWID); err != nil {
			return types.ParseResult{
				Type:         "error",
				ErrorCode:    "HWID_MISMATCH",
				ErrorMessage: err.Error(),
			}
		}
		return types.ParseResult{
			Type: "subscription_url",
			URL:  input,
		}
	}

	// 4. Raw JSON (HappRoutingProfile, Xray config/array, or sing-box JSON)
	if strings.HasPrefix(input, "{") || strings.HasPrefix(input, "[") {
		if strings.HasPrefix(input, "{") {
			var probe map[string]any
			isProxyConfig := false
			if json.Unmarshal([]byte(input), &probe) == nil {
				for _, k := range []string{"outbounds", "protocol", "type", "inbounds"} {
					if _, exists := probe[k]; exists {
						isProxyConfig = true
						break
					}
				}
			}
			var rp types.HappRoutingProfile
			if !isProxyConfig && json.Unmarshal([]byte(input), &rp) == nil &&
				(len(rp.DirectSites) > 0 || len(rp.ProxySites) > 0 || len(rp.BlockSites) > 0 ||
					len(rp.DirectIP) > 0 || len(rp.ProxyIP) > 0 || len(rp.BlockIP) > 0 ||
					rp.RouteOrder != "" || rp.GlobalProxy != "" || rp.RemoteDNSDomain != "") {
				return types.ParseResult{
					Type:           "routing",
					RoutingProfile: &rp,
					AutoActivate:   false,
				}
			}
		}
		nodes := ParseJSONNodes(input)
		if len(nodes) > 0 {
			return types.ParseResult{
				Type:  "nodes",
				Nodes: nodes,
			}
		}
	}

	// 5. WireGuard INI config (.conf) or Clash/Mihomo YAML (proxies:)
	if wgNodes := ParseWireGuardINI(input); len(wgNodes) > 0 {
		return types.ParseResult{
			Type:  "nodes",
			Nodes: wgNodes,
		}
	}
	if clashNodes := ParseClashYAML(input); len(clashNodes) > 0 {
		return types.ParseResult{
			Type:  "nodes",
			Nodes: clashNodes,
		}
	}

	// 6. Base64-encoded list of links or multi-line URI list
	nodes := ParseNodeList(input)
	if len(nodes) > 0 {
		return types.ParseResult{
			Type:  "nodes",
			Nodes: nodes,
		}
	}

	return types.ParseResult{
		Type:         "error",
		ErrorCode:    "INVALID_FORMAT",
		ErrorMessage: "Не удалось распознать ссылку, подписку или конфигурацию",
	}
}

func parseRoutingDeeplink(b64 string, autoActivate bool) types.ParseResult {
	b64 = strings.TrimSpace(b64)
	if unesc, err := url.QueryUnescape(b64); err == nil {
		b64 = unesc
	}
	raw, err := decodeBase64Flexible(b64)
	if err != nil {
		return types.ParseResult{
			Type:         "error",
			ErrorCode:    "INVALID_FORMAT",
			ErrorMessage: "Некорректный Base64 профиля маршрутизации",
		}
	}
	var rp types.HappRoutingProfile
	if err := json.Unmarshal(raw, &rp); err != nil {
		return types.ParseResult{
			Type:         "error",
			ErrorCode:    "INVALID_FORMAT",
			ErrorMessage: "Некорректный JSON профиля маршрутизации",
		}
	}
	return types.ParseResult{
		Type:           "routing",
		RoutingProfile: &rp,
		AutoActivate:   autoActivate,
	}
}

func parsePerAppDeeplink(rest string) types.ParseResult {
	parts := strings.SplitN(rest, "/", 2)
	action := "add"
	payload := rest
	if len(parts) == 2 && (parts[0] == "add" || parts[0] == "set") {
		action = parts[0]
		payload = parts[1]
	}
	raw, err := decodeBase64Flexible(strings.TrimSpace(payload))
	if err != nil {
		raw = []byte(payload)
	}
	var cfg types.PerAppConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		// Fallback: comma-separated identifiers
		items := strings.Split(string(raw), ",")
		var ids []string
		for _, it := range items {
			if t := strings.TrimSpace(it); t != "" {
				ids = append(ids, t)
			}
		}
		cfg = types.PerAppConfig{Mode: "bypass", Identifiers: ids}
	}
	return types.ParseResult{
		Type:         "per_app",
		PerAppAction: action,
		PerApp:       &cfg,
	}
}

// ParseNodeList parses newline-separated or base64-encoded proxy URIs.
func ParseNodeList(raw string) []types.ParsedNode {
	content := strings.TrimSpace(strings.TrimPrefix(raw, "\uFEFF"))
	if content == "" {
		return nil
	}
	if !strings.Contains(content, "://") {
		if decoded, err := decodeBase64Flexible(content); err == nil {
			content = strings.TrimSpace(strings.TrimPrefix(string(decoded), "\uFEFF"))
			if wgNodes := ParseWireGuardINI(content); len(wgNodes) > 0 {
				return wgNodes
			}
			if clashNodes := ParseClashYAML(content); len(clashNodes) > 0 {
				return clashNodes
			}
			if strings.HasPrefix(content, "{") || strings.HasPrefix(content, "[") {
				if jNodes := ParseJSONNodes(content); len(jNodes) > 0 {
					return jNodes
				}
			}
		}
	}

	var nodes []types.ParsedNode
	seen := make(map[string]struct{})
	for _, line := range strings.Split(content, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") {
			continue
		}
		if _, dup := seen[line]; dup {
			continue
		}
		if node, err := ParseNodeURI(line); err == nil {
			seen[line] = struct{}{}
			nodes = append(nodes, node)
		}
	}
	return nodes
}

// ParseJSONNodes extracts proxy outbounds from an Xray config, JSON array, or sing-box JSON.
func ParseJSONNodes(raw string) []types.ParsedNode {
	cleaned := strings.TrimSpace(strings.TrimPrefix(raw, "\uFEFF"))
	if strings.HasPrefix(cleaned, "[") {
		var arr []map[string]any
		if err := json.Unmarshal([]byte(cleaned), &arr); err == nil {
			var nodes []types.ParsedNode
			for i, item := range arr {
				if _, hasOutbounds := item["outbounds"]; hasOutbounds {
					subB, _ := json.Marshal(item)
					nodes = append(nodes, ParseJSONNodes(string(subB))...)
					continue
				}
				if node, ok := parseSingleJSONOutbound(item, i); ok {
					nodes = append(nodes, node)
				}
			}
			return nodes
		}
		return nil
	}

	var full map[string]any
	if err := json.Unmarshal([]byte(cleaned), &full); err == nil {
		if outbounds, ok := full["outbounds"].([]any); ok {
			var nodes []types.ParsedNode
			for i, ob := range outbounds {
				obMap, ok := ob.(map[string]any)
				if !ok {
					continue
				}
				if node, ok := parseSingleJSONOutbound(obMap, i); ok {
					nodes = append(nodes, node)
				}
			}
			return nodes
		}
		if node, ok := parseSingleJSONOutbound(full, 0); ok {
			return []types.ParsedNode{node}
		}
	}
	return nil
}

func parseSingleJSONOutbound(obMap map[string]any, idx int) (types.ParsedNode, bool) {
	if proto, _ := obMap["protocol"].(string); proto != "" {
		if proto == "freedom" || proto == "blackhole" || proto == "dns" || proto == "loopback" {
			return types.ParsedNode{}, false
		}
		b, _ := json.Marshal(obMap)
		tag, _ := obMap["tag"].(string)
		if tag == "" {
			tag = fmt.Sprintf("%s #%d", strings.ToUpper(proto), idx+1)
		}
		addr, port := extractAddressPort(obMap)
		return types.ParsedNode{
			Name:         tag,
			CountryCode:  DetectCountryCode(tag),
			Protocol:     proto,
			Address:      addr,
			Port:         port,
			RawURI:       string(b),
			OutboundJSON: b,
		}, true
	}

	// sing-box outbound format ("type" + "server" + "server_port")
	typ := strings.ToLower(stringFromAny(obMap["type"], ""))
	if typ == "" || typ == "direct" || typ == "block" || typ == "dns" || typ == "selector" || typ == "urltest" {
		return types.ParsedNode{}, false
	}
	host := stringFromAny(obMap["server"], "")
	port := intFromAny(obMap["server_port"], 0)
	if host == "" || port <= 0 {
		return types.ParsedNode{}, false
	}
	tag := nonEmpty(stringFromAny(obMap["tag"], ""), fmt.Sprintf("%s #%d", strings.ToUpper(typ), idx+1))

	var out map[string]any
	proto := typ
	switch typ {
	case "vless":
		user := map[string]any{
			"id":         stringFromAny(obMap["uuid"], ""),
			"encryption": "none",
		}
		if flow := stringFromAny(obMap["flow"], ""); flow != "" {
			user["flow"] = flow
		}
		out = map[string]any{
			"tag":      "proxy",
			"protocol": "vless",
			"settings": map[string]any{
				"vnext": []any{map[string]any{"address": host, "port": port, "users": []any{user}}},
			},
			"streamSettings": buildStreamFromSingBox(obMap, host),
		}
	case "vmess":
		out = map[string]any{
			"tag":      "proxy",
			"protocol": "vmess",
			"settings": map[string]any{
				"vnext": []any{map[string]any{
					"address": host,
					"port":    port,
					"users": []any{map[string]any{
						"id":       stringFromAny(obMap["uuid"], ""),
						"alterId":  intFromAny(obMap["alter_id"], 0),
						"security": stringFromAny(obMap["security"], "auto"),
					}},
				}},
			},
			"streamSettings": buildStreamFromSingBox(obMap, host),
		}
	case "trojan":
		out = map[string]any{
			"tag":      "proxy",
			"protocol": "trojan",
			"settings": map[string]any{
				"servers": []any{map[string]any{
					"address":  host,
					"port":     port,
					"password": stringFromAny(obMap["password"], ""),
				}},
			},
			"streamSettings": buildStreamFromSingBox(obMap, host),
		}
	case "shadowsocks", "ss":
		proto = "shadowsocks"
		out = map[string]any{
			"tag":      "proxy",
			"protocol": "shadowsocks",
			"settings": map[string]any{
				"servers": []any{map[string]any{
					"address":  host,
					"port":     port,
					"method":   stringFromAny(obMap["method"], ""),
					"password": stringFromAny(obMap["password"], ""),
				}},
			},
		}
	case "hysteria2":
		proto = "hysteria"
		q := url.Values{}
		q.Set("auth", stringFromAny(obMap["password"], ""))
		if tlsMap, ok := obMap["tls"].(map[string]any); ok {
			q.Set("sni", nonEmpty(stringFromAny(tlsMap["server_name"], ""), host))
			if ins, ok := tlsMap["insecure"].(bool); ok && ins {
				q.Set("insecure", "1")
			}
		}
		if obfsMap, ok := obMap["obfs"].(map[string]any); ok {
			q.Set("obfs", stringFromAny(obfsMap["type"], ""))
			q.Set("obfs-password", stringFromAny(obfsMap["password"], ""))
		}
		uri := fmt.Sprintf("hy2://%s@%s?%s#%s",
			url.QueryEscape(q.Get("auth")),
			netJoinHostPort(host, port),
			q.Encode(),
			url.PathEscape(tag),
		)
		if node, err := parseHysteria2(uri); err == nil {
			node.Name = tag
			node.CountryCode = DetectCountryCode(tag)
			return node, true
		}
		return types.ParsedNode{}, false
	case "socks":
		srv := map[string]any{"address": host, "port": port}
		if u := stringFromAny(obMap["username"], ""); u != "" {
			srv["users"] = []any{map[string]any{"user": u, "pass": stringFromAny(obMap["password"], "")}}
		}
		out = map[string]any{
			"tag":      "proxy",
			"protocol": "socks",
			"settings": map[string]any{"servers": []any{srv}},
		}
	default:
		return types.ParsedNode{}, false
	}

	b, _ := json.Marshal(out)
	return types.ParsedNode{
		Name:         tag,
		CountryCode:  DetectCountryCode(tag),
		Protocol:     proto,
		Address:      host,
		Port:         port,
		RawURI:       string(b),
		OutboundJSON: b,
	}, true
}

func buildStreamFromSingBox(obMap map[string]any, defaultHost string) map[string]any {
	q := url.Values{}
	if tlsMap, ok := obMap["tls"].(map[string]any); ok {
		enabled, hasEn := tlsMap["enabled"].(bool)
		if !hasEn || enabled {
			sni := nonEmpty(stringFromAny(tlsMap["server_name"], ""), defaultHost)
			q.Set("sni", sni)
			if realityMap, ok := tlsMap["reality"].(map[string]any); ok {
				if rEn, ok := realityMap["enabled"].(bool); ok && rEn {
					q.Set("security", "reality")
					q.Set("pbk", stringFromAny(realityMap["public_key"], ""))
					q.Set("sid", stringFromAny(realityMap["short_id"], ""))
					if spx := stringFromAny(realityMap["spider_x"], ""); spx != "" {
						q.Set("spx", spx)
					}
				}
			}
			if q.Get("security") == "" {
				q.Set("security", "tls")
			}
			if ins, ok := tlsMap["insecure"].(bool); ok && ins {
				q.Set("allowInsecure", "1")
			}
			if utlsMap, ok := tlsMap["utls"].(map[string]any); ok {
				if fp := stringFromAny(utlsMap["fingerprint"], ""); fp != "" {
					q.Set("fp", fp)
				}
			}
			if alpnArr, ok := tlsMap["alpn"].([]any); ok && len(alpnArr) > 0 {
				var items []string
				for _, a := range alpnArr {
					if s, ok := a.(string); ok && s != "" {
						items = append(items, s)
					}
				}
				if len(items) > 0 {
					q.Set("alpn", strings.Join(items, ","))
				}
			}
		}
	}
	if trMap, ok := obMap["transport"].(map[string]any); ok {
		trType := strings.ToLower(stringFromAny(trMap["type"], "tcp"))
		q.Set("type", trType)
		if path := stringFromAny(trMap["path"], ""); path != "" {
			q.Set("path", path)
		}
		if sn := nonEmpty(stringFromAny(trMap["service_name"], ""), stringFromAny(trMap["serviceName"], "")); sn != "" {
			q.Set("serviceName", sn)
		}
		if h := stringFromAny(trMap["host"], ""); h != "" {
			q.Set("host", h)
		} else if hArr, ok := trMap["host"].([]any); ok && len(hArr) > 0 {
			var hosts []string
			for _, it := range hArr {
				if s := strings.TrimSpace(fmt.Sprint(it)); s != "" {
					hosts = append(hosts, s)
				}
			}
			if len(hosts) > 0 {
				q.Set("host", strings.Join(hosts, ","))
			}
		} else if hdrs, ok := trMap["headers"].(map[string]any); ok {
			if h := nonEmpty(stringFromAny(hdrs["Host"], ""), stringFromAny(hdrs["host"], "")); h != "" {
				q.Set("host", h)
			}
		}
	}
	return buildStreamSettings(q, defaultHost)
}

// ParseWireGuardINI parses standard WireGuard .conf INI configs into a node.
func ParseWireGuardINI(raw string) []types.ParsedNode {
	lower := strings.ToLower(raw)
	if !strings.Contains(lower, "[interface]") || !strings.Contains(lower, "[peer]") {
		return nil
	}
	var section, privKey, addr, mtu, pubKey, psk, endpoint, allowedIPs string
	peerLocked := false
	for _, line := range strings.Split(raw, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";") {
			continue
		}
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			nextSec := strings.ToLower(strings.TrimSpace(line[1 : len(line)-1]))
			if section == "peer" && pubKey != "" && endpoint != "" {
				peerLocked = true
			}
			section = nextSec
			continue
		}
		kv := strings.SplitN(line, "=", 2)
		if len(kv) != 2 {
			continue
		}
		k := strings.ToLower(strings.TrimSpace(kv[0]))
		v := strings.TrimSpace(kv[1])
		switch section {
		case "interface":
			switch k {
			case "privatekey":
				privKey = v
			case "address":
				addr = v
			case "mtu":
				mtu = v
			}
		case "peer":
			if peerLocked {
				continue
			}
			switch k {
			case "publickey":
				pubKey = v
			case "presharedkey":
				psk = v
			case "endpoint":
				endpoint = v
			case "allowedips":
				allowedIPs = v
			}
		}
	}
	if privKey == "" || pubKey == "" || endpoint == "" {
		return nil
	}
	q := url.Values{}
	q.Set("publickey", pubKey)
	if addr != "" {
		q.Set("address", addr)
	}
	if mtu != "" {
		q.Set("mtu", mtu)
	}
	if psk != "" {
		q.Set("presharedkey", psk)
	}
	if allowedIPs != "" {
		q.Set("allowedips", allowedIPs)
	}
	uri := fmt.Sprintf("wireguard://%s@%s?%s#%s", url.PathEscape(privKey), endpoint, q.Encode(), url.PathEscape("WireGuard"))
	node, err := parseWireGuard(uri)
	if err != nil {
		return nil
	}
	return []types.ParsedNode{node}
}

// ParseClashYAML parses Clash / Mihomo YAML subscriptions containing a `proxies:` section.
func ParseClashYAML(raw string) []types.ParsedNode {
	if !strings.Contains(raw, "proxies:") {
		return nil
	}
	var doc struct {
		Proxies []map[any]any `yaml:"proxies"`
	}
	if err := yaml.Unmarshal([]byte(raw), &doc); err != nil || len(doc.Proxies) == 0 {
		return nil
	}
	var nodes []types.ParsedNode
	for _, p := range doc.Proxies {
		m := normalizeYAMLMap(p)
		typ := strings.ToLower(stringFromAny(m["type"], ""))
		name := nonEmpty(stringFromAny(m["name"], ""), stringFromAny(m["server"], ""))
		host := stringFromAny(m["server"], "")
		port := intFromAny(m["port"], 0)
		if host == "" || port <= 0 {
			continue
		}
		q := url.Values{}
		if net := stringFromAny(m["network"], ""); net != "" {
			q.Set("type", net)
		}
		if tlsBool, ok := m["tls"].(bool); ok && tlsBool {
			q.Set("security", "tls")
		}
		if sni := nonEmpty(stringFromAny(m["servername"], ""), stringFromAny(m["sni"], "")); sni != "" {
			q.Set("sni", sni)
		}
		if fp := stringFromAny(m["client-fingerprint"], ""); fp != "" {
			q.Set("fp", fp)
		}
		if skip, ok := m["skip-cert-verify"].(bool); ok && skip {
			q.Set("allowInsecure", "1")
		}
		if alpnArr, ok := m["alpn"].([]any); ok && len(alpnArr) > 0 {
			var parts []string
			for _, a := range alpnArr {
				if s, ok := a.(string); ok && s != "" {
					parts = append(parts, s)
				}
			}
			q.Set("alpn", strings.Join(parts, ","))
		}
		if ro, ok := m["reality-opts"].(map[string]any); ok {
			q.Set("security", "reality")
			q.Set("pbk", stringFromAny(ro["public-key"], ""))
			q.Set("sid", stringFromAny(ro["short-id"], ""))
			if spx := stringFromAny(ro["spider-x"], ""); spx != "" {
				q.Set("spx", spx)
			}
		}
		if ws, ok := m["ws-opts"].(map[string]any); ok {
			q.Set("type", "ws")
			q.Set("path", stringFromAny(ws["path"], "/"))
			if hdrs, ok := ws["headers"].(map[string]any); ok {
				if h := nonEmpty(stringFromAny(hdrs["Host"], ""), stringFromAny(hdrs["host"], "")); h != "" {
					q.Set("host", h)
				}
			}
		}
		if grpc, ok := m["grpc-opts"].(map[string]any); ok {
			q.Set("type", "grpc")
			q.Set("serviceName", stringFromAny(grpc["grpc-service-name"], ""))
		}
		if h2, ok := m["h2-opts"].(map[string]any); ok {
			q.Set("type", "http")
			if p := stringFromAny(h2["path"], ""); p != "" {
				q.Set("path", p)
			}
			if hArr, ok := h2["host"].([]any); ok && len(hArr) > 0 {
				var hosts []string
				for _, it := range hArr {
					if s := strings.TrimSpace(fmt.Sprint(it)); s != "" {
						hosts = append(hosts, s)
					}
				}
				if len(hosts) > 0 {
					q.Set("host", strings.Join(hosts, ","))
				}
			}
		}
		if httpOpts, ok := m["http-opts"].(map[string]any); ok {
			q.Set("type", "http")
			if pArr, ok := httpOpts["path"].([]any); ok && len(pArr) > 0 {
				q.Set("path", fmt.Sprint(pArr[0]))
			} else if p := stringFromAny(httpOpts["path"], ""); p != "" {
				q.Set("path", p)
			}
			if hdrs, ok := httpOpts["headers"].(map[string]any); ok {
				if hArr, ok := hdrs["Host"].([]any); ok && len(hArr) > 0 {
					q.Set("host", fmt.Sprint(hArr[0]))
				} else if h := nonEmpty(stringFromAny(hdrs["Host"], ""), stringFromAny(hdrs["host"], "")); h != "" {
					q.Set("host", h)
				}
			}
		}
		if huOpts, ok := m["httpupgrade-opts"].(map[string]any); ok {
			q.Set("type", "httpupgrade")
			q.Set("path", stringFromAny(huOpts["path"], "/"))
			if h := stringFromAny(huOpts["host"], ""); h != "" {
				q.Set("host", h)
			}
		}
		if xhOpts, ok := m["xhttp-opts"].(map[string]any); ok {
			q.Set("type", "xhttp")
			q.Set("path", stringFromAny(xhOpts["path"], "/"))
			if h := stringFromAny(xhOpts["host"], ""); h != "" {
				q.Set("host", h)
			}
			if mode := stringFromAny(xhOpts["mode"], ""); mode != "" {
				q.Set("mode", mode)
			}
		}

		var uri string
		switch typ {
		case "vless":
			q.Set("encryption", nonEmpty(stringFromAny(m["encryption"], ""), "none"))
			if flow := stringFromAny(m["flow"], ""); flow != "" {
				q.Set("flow", flow)
			}
			uri = fmt.Sprintf("vless://%s@%s?%s#%s", url.PathEscape(stringFromAny(m["uuid"], "")), netJoinHostPort(host, port), q.Encode(), url.PathEscape(name))
		case "trojan":
			uri = fmt.Sprintf("trojan://%s@%s?%s#%s", url.PathEscape(stringFromAny(m["password"], "")), netJoinHostPort(host, port), q.Encode(), url.PathEscape(name))
		case "ss":
			method := stringFromAny(m["cipher"], "")
			pass := stringFromAny(m["password"], "")
			cred := base64.RawURLEncoding.EncodeToString([]byte(method + ":" + pass))
			uri = fmt.Sprintf("ss://%s@%s#%s", cred, netJoinHostPort(host, port), url.PathEscape(name))
		case "vmess":
			vmap := map[string]any{
				"v":    "2",
				"ps":   name,
				"add":  host,
				"port": port,
				"id":   stringFromAny(m["uuid"], ""),
				"aid":  intFromAny(m["alterId"], 0),
				"scy":  stringFromAny(m["cipher"], "auto"),
				"net":  nonEmpty(q.Get("type"), "tcp"),
				"path": q.Get("path"),
				"host": q.Get("host"),
				"sni":  q.Get("sni"),
				"fp":   q.Get("fp"),
				"alpn": q.Get("alpn"),
			}
			if q.Get("security") == "tls" {
				vmap["tls"] = "tls"
			}
			if q.Get("allowInsecure") == "1" {
				vmap["allowInsecure"] = true
			}
			vb, _ := json.Marshal(vmap)
			uri = "vmess://" + base64.StdEncoding.EncodeToString(vb)
		case "hysteria2", "hy2":
			if obfs := stringFromAny(m["obfs"], ""); obfs != "" {
				q.Set("obfs", obfs)
				q.Set("obfs-password", stringFromAny(m["obfs-password"], ""))
			}
			if mports := stringFromAny(m["ports"], ""); mports != "" {
				q.Set("mport", mports)
			}
			uri = fmt.Sprintf("hy2://%s@%s?%s#%s", url.PathEscape(stringFromAny(m["password"], "")), netJoinHostPort(host, port), q.Encode(), url.PathEscape(name))
		case "socks5":
			if u := stringFromAny(m["username"], ""); u != "" {
				uri = fmt.Sprintf("socks5://%s:%s@%s#%s", url.PathEscape(u), url.PathEscape(stringFromAny(m["password"], "")), netJoinHostPort(host, port), url.PathEscape(name))
			} else {
				uri = fmt.Sprintf("socks5://%s#%s", netJoinHostPort(host, port), url.PathEscape(name))
			}
		case "wireguard":
			priv := stringFromAny(m["private-key"], "")
			pub := stringFromAny(m["public-key"], "")
			if priv == "" || pub == "" {
				continue
			}
			wq := url.Values{}
			wq.Set("publickey", pub)
			if ip := stringFromAny(m["ip"], ""); ip != "" {
				if !strings.Contains(ip, "/") {
					ip += "/32"
				}
				wq.Set("address", ip)
			}
			if mtu := intFromAny(m["mtu"], 0); mtu > 0 {
				wq.Set("mtu", strconv.Itoa(mtu))
			}
			if psk := stringFromAny(m["pre-shared-key"], ""); psk != "" {
				wq.Set("presharedkey", psk)
			}
			uri = fmt.Sprintf("wireguard://%s@%s?%s#%s", url.PathEscape(priv), netJoinHostPort(host, port), wq.Encode(), url.PathEscape(name))
		default:
			continue
		}
		if node, err := ParseNodeURI(uri); err == nil {
			node.Name = name
			node.CountryCode = DetectCountryCode(name)
			nodes = append(nodes, node)
		}
	}
	return nodes
}

func normalizeYAMLMap(in map[any]any) map[string]any {
	out := make(map[string]any, len(in))
	for k, v := range in {
		ks := fmt.Sprint(k)
		out[ks] = normalizeYAMLValue(v)
	}
	return out
}

func normalizeYAMLValue(v any) any {
	switch x := v.(type) {
	case map[any]any:
		return normalizeYAMLMap(x)
	case []any:
		out := make([]any, len(x))
		for i, item := range x {
			out[i] = normalizeYAMLValue(item)
		}
		return out
	default:
		return v
	}
}

// ParseNodeURI parses a single vless/vmess/trojan/ss/hy2/socks/wireguard URI into an Xray outbound.
func ParseNodeURI(uri string) (types.ParsedNode, error) {
	lower := strings.ToLower(uri)
	switch {
	case strings.HasPrefix(lower, "vless://"):
		return parseVLESS(uri)
	case strings.HasPrefix(lower, "vmess://"):
		return parseVMess(uri)
	case strings.HasPrefix(lower, "trojan://"):
		return parseTrojan(uri)
	case strings.HasPrefix(lower, "ss://"):
		return parseShadowsocks(uri)
	case strings.HasPrefix(lower, "socks://") || strings.HasPrefix(lower, "socks5://") || strings.HasPrefix(lower, "socks4://"):
		return parseSocks(uri)
	case strings.HasPrefix(lower, "hy2://") || strings.HasPrefix(lower, "hysteria2://") || strings.HasPrefix(lower, "hysteria://"):
		return parseHysteria2(uri)
	case strings.HasPrefix(lower, "wireguard://") || strings.HasPrefix(lower, "wg://"):
		return parseWireGuard(uri)
	default:
		return types.ParsedNode{}, fmt.Errorf("unsupported scheme")
	}
}

func parseVLESS(raw string) (types.ParsedNode, error) {
	u, err := url.Parse(raw)
	if err != nil {
		return types.ParsedNode{}, err
	}
	if u.User == nil || u.User.Username() == "" {
		return types.ParsedNode{}, fmt.Errorf("missing vless user id")
	}
	uuid := u.User.Username()
	host := u.Hostname()
	if host == "" {
		return types.ParsedNode{}, fmt.Errorf("missing vless host")
	}
	port, _ := strconv.Atoi(u.Port())
	if port == 0 {
		port = 443
	}
	q := u.Query()
	name := decodeRemark(u.Fragment, host)

	userMap := map[string]any{
		"id":         uuid,
		"encryption": nonEmpty(q.Get("encryption"), "none"),
	}
	if flow := q.Get("flow"); flow != "" {
		userMap["flow"] = flow
	}

	outbound := map[string]any{
		"tag":      "proxy",
		"protocol": "vless",
		"settings": map[string]any{
			"vnext": []any{
				map[string]any{
					"address": host,
					"port":    port,
					"users":   []any{userMap},
				},
			},
		},
		"streamSettings": buildStreamSettings(q, host),
	}
	b, _ := json.Marshal(outbound)
	return types.ParsedNode{
		Name:         name,
		CountryCode:  DetectCountryCode(name),
		Protocol:     "vless",
		Address:      host,
		Port:         port,
		RawURI:       raw,
		OutboundJSON: b,
	}, nil
}

func parseTrojan(raw string) (types.ParsedNode, error) {
	u, err := url.Parse(raw)
	if err != nil {
		return types.ParsedNode{}, err
	}
	password := ""
	if u.User != nil {
		if pass, ok := u.User.Password(); ok {
			password = u.User.Username() + ":" + pass
		} else {
			password = u.User.Username()
		}
		if rawAuth := u.User.String(); strings.Contains(rawAuth, ":") {
			if unesc, err := url.PathUnescape(rawAuth); err == nil {
				password = unesc
			}
		} else if unesc, err := url.PathUnescape(password); err == nil {
			password = unesc
		}
	}
	host := u.Hostname()
	if host == "" {
		return types.ParsedNode{}, fmt.Errorf("missing trojan host")
	}
	port, _ := strconv.Atoi(u.Port())
	if port == 0 {
		port = 443
	}
	q := u.Query()
	if q.Get("security") == "" {
		q.Set("security", "tls")
	}
	name := decodeRemark(u.Fragment, host)

	outbound := map[string]any{
		"tag":      "proxy",
		"protocol": "trojan",
		"settings": map[string]any{
			"servers": []any{
				map[string]any{
					"address":  host,
					"port":     port,
					"password": password,
				},
			},
		},
		"streamSettings": buildStreamSettings(q, host),
	}
	b, _ := json.Marshal(outbound)
	return types.ParsedNode{
		Name:         name,
		CountryCode:  DetectCountryCode(name),
		Protocol:     "trojan",
		Address:      host,
		Port:         port,
		RawURI:       raw,
		OutboundJSON: b,
	}, nil
}

func parseVMess(raw string) (types.ParsedNode, error) {
	payload := raw
	if len(raw) >= len("vmess://") && strings.EqualFold(raw[:len("vmess://")], "vmess://") {
		payload = raw[len("vmess://"):]
	}
	if strings.Contains(payload, "@") {
		// Fallback URL-style vmess://uuid@host:port?...
		u, err := url.Parse(raw)
		if err != nil {
			return types.ParsedNode{}, err
		}
		if u.User == nil || u.User.Username() == "" {
			return types.ParsedNode{}, fmt.Errorf("missing vmess user id")
		}
		q := u.Query()
		host := u.Hostname()
		port, _ := strconv.Atoi(u.Port())
		if port == 0 {
			port = 443
		}
		name := decodeRemark(u.Fragment, host)
		outbound := map[string]any{
			"tag":      "proxy",
			"protocol": "vmess",
			"settings": map[string]any{
				"vnext": []any{
					map[string]any{
						"address": host,
						"port":    port,
						"users": []any{
							map[string]any{
								"id":       u.User.Username(),
								"security": nonEmpty(q.Get("encryption"), "auto"),
							},
						},
					},
				},
			},
			"streamSettings": buildStreamSettings(q, host),
		}
		b, _ := json.Marshal(outbound)
		return types.ParsedNode{
			Name: name, CountryCode: DetectCountryCode(name), Protocol: "vmess",
			Address: host, Port: port, RawURI: raw, OutboundJSON: b,
		}, nil
	}

	decoded, err := decodeBase64Flexible(payload)
	if err != nil {
		return types.ParsedNode{}, err
	}
	var cfg map[string]any
	if err := json.Unmarshal(decoded, &cfg); err != nil {
		return types.ParsedNode{}, err
	}
	host, _ := cfg["add"].(string)
	port := intFromAny(cfg["port"], 443)
	uuid, _ := cfg["id"].(string)
	aid := intFromAny(cfg["aid"], 0)
	scy := stringFromAny(cfg["scy"], "auto")
	name := decodeRemark(stringFromAny(cfg["ps"], ""), host)

	q := url.Values{}
	q.Set("type", stringFromAny(cfg["net"], "tcp"))
	q.Set("security", stringFromAny(cfg["tls"], "none"))
	q.Set("headerType", stringFromAny(cfg["type"], ""))
	q.Set("sni", stringFromAny(cfg["sni"], ""))
	q.Set("host", stringFromAny(cfg["host"], ""))
	q.Set("path", stringFromAny(cfg["path"], ""))
	q.Set("fp", stringFromAny(cfg["fp"], ""))
	q.Set("alpn", stringFromAny(cfg["alpn"], ""))
	if ins, ok := cfg["allowInsecure"].(bool); ok && ins {
		q.Set("allowInsecure", "1")
	} else if insNum, ok := cfg["allowInsecure"].(float64); ok && insNum == 1 {
		q.Set("allowInsecure", "1")
	} else if insStr, ok := cfg["allowInsecure"].(string); ok && isTruthyParam(insStr) {
		q.Set("allowInsecure", "1")
	} else if vc, ok := cfg["verify_cert"].(bool); ok && !vc {
		q.Set("allowInsecure", "1")
	}
	if strings.EqualFold(q.Get("type"), "grpc") {
		if q.Get("serviceName") == "" {
			q.Set("serviceName", q.Get("path"))
		}
		if q.Get("authority") == "" && q.Get("host") != "" {
			q.Set("authority", q.Get("host"))
		}
	}
	if tlsVal := strings.ToLower(q.Get("security")); isTruthyParam(tlsVal) {
		q.Set("security", "tls")
	}

	outbound := map[string]any{
		"tag":      "proxy",
		"protocol": "vmess",
		"settings": map[string]any{
			"vnext": []any{
				map[string]any{
					"address": host,
					"port":    port,
					"users": []any{
						map[string]any{
							"id":       uuid,
							"alterId":  aid,
							"security": scy,
						},
					},
				},
			},
		},
		"streamSettings": buildStreamSettings(q, host),
	}
	b, _ := json.Marshal(outbound)
	return types.ParsedNode{
		Name:         name,
		CountryCode:  DetectCountryCode(name),
		Protocol:     "vmess",
		Address:      host,
		Port:         port,
		RawURI:       raw,
		OutboundJSON: b,
	}, nil
}

func parseShadowsocks(raw string) (types.ParsedNode, error) {
	body := raw[len("ss://"):]
	frag := ""
	if idx := strings.Index(body, "#"); idx != -1 {
		frag = body[idx+1:]
		body = body[:idx]
	}

	// Legacy ss://base64(method:pass@host:port) when no '@' is present in the URI body
	if !strings.Contains(body, "@") {
		basePart := body
		if qIdx := strings.Index(basePart, "?"); qIdx != -1 {
			basePart = basePart[:qIdx]
		}
		basePart = strings.TrimSuffix(basePart, "/")
		decoded, err := decodeBase64Flexible(basePart)
		if err != nil {
			return types.ParsedNode{}, err
		}
		raw = "ss://" + string(decoded)
		if frag != "" {
			raw += "#" + frag
		}
	}

	u, err := url.Parse(raw)
	if err != nil {
		return types.ParsedNode{}, err
	}
	host := u.Hostname()
	port, _ := strconv.Atoi(u.Port())
	if host == "" || port <= 0 {
		return types.ParsedNode{}, fmt.Errorf("invalid shadowsocks server address or port")
	}
	name := decodeRemark(nonEmpty(u.Fragment, frag), host)

	var method, password string
	if u.User != nil {
		userInfo := u.User.Username()
		if pass, ok := u.User.Password(); ok {
			// Plain method:pass (supports SS-2022 where pass already contains Base64 keys/colons)
			method = userInfo
			// Reconstruct full userinfo after first colon in case pass had unescaped ':'
			if rawAuth := u.User.String(); strings.Contains(rawAuth, ":") {
				parts := strings.SplitN(rawAuth, ":", 2)
				if unescMethod, e1 := url.PathUnescape(parts[0]); e1 == nil {
					method = unescMethod
				}
				if unescPass, e2 := url.PathUnescape(parts[1]); e2 == nil {
					password = unescPass
				} else {
					password = pass
				}
			} else {
				password = pass
			}
		} else if decoded, err := decodeBase64Flexible(userInfo); err == nil {
			parts := strings.SplitN(string(decoded), ":", 2)
			if len(parts) == 2 {
				method, password = parts[0], parts[1]
			}
		}
	}
	if method == "" {
		return types.ParsedNode{}, fmt.Errorf("invalid shadowsocks credentials")
	}

	outbound := map[string]any{
		"tag":      "proxy",
		"protocol": "shadowsocks",
		"settings": map[string]any{
			"servers": []any{
				map[string]any{
					"address":  host,
					"port":     port,
					"method":   method,
					"password": password,
				},
			},
		},
	}
	b, _ := json.Marshal(outbound)
	return types.ParsedNode{
		Name:         nonEmpty(name, host),
		CountryCode:  DetectCountryCode(name),
		Protocol:     "shadowsocks",
		Address:      host,
		Port:         port,
		RawURI:       raw,
		OutboundJSON: b,
	}, nil
}

func parseSocks(raw string) (types.ParsedNode, error) {
	u, err := url.Parse(raw)
	if err != nil {
		return types.ParsedNode{}, err
	}
	host := u.Hostname()
	if host == "" {
		return types.ParsedNode{}, fmt.Errorf("missing socks host")
	}
	port, _ := strconv.Atoi(u.Port())
	if port == 0 {
		port = 1080
	}
	name := decodeRemark(u.Fragment, host)
	srv := map[string]any{"address": host, "port": port}
	if u.User != nil && u.User.Username() != "" {
		user := u.User.Username()
		pass, hasPass := u.User.Password()
		// Shadowrocket / Telegram style: socks://base64(user:pass)@host:port#name
		if !hasPass {
			if decoded, err := decodeBase64Flexible(user); err == nil {
				parts := strings.SplitN(string(decoded), ":", 2)
				if len(parts) == 2 {
					user, pass = parts[0], parts[1]
					hasPass = true
				}
			}
		}
		if hasPass || user != "" {
			srv["users"] = []any{map[string]any{"user": user, "pass": pass}}
		}
	}
	outbound := map[string]any{
		"tag":      "proxy",
		"protocol": "socks",
		"settings": map[string]any{"servers": []any{srv}},
	}
	b, _ := json.Marshal(outbound)
	return types.ParsedNode{
		Name: name, CountryCode: DetectCountryCode(name), Protocol: "socks",
		Address: host, Port: port, RawURI: raw, OutboundJSON: b,
	}, nil
}

func parseHysteria2(raw string) (types.ParsedNode, error) {
	normalizedRaw, mportFromHost := extractPortRangeBeforeParse(raw)
	u, err := url.Parse(normalizedRaw)
	if err != nil {
		return types.ParsedNode{}, err
	}
	host := u.Hostname()
	port, _ := strconv.Atoi(u.Port())
	if port == 0 {
		port = 443
	}
	q := u.Query()
	name := decodeRemark(u.Fragment, host)
	password := ""
	if u.User != nil {
		if pass, ok := u.User.Password(); ok {
			password = u.User.Username() + ":" + pass
		} else {
			password = u.User.Username()
		}
		if unesc, err := url.PathUnescape(password); err == nil {
			password = unesc
		}
	}
	if password == "" {
		password = nonEmpty(q.Get("auth"), q.Get("password"))
	}

	alpnList := []string{"h3"}
	if alpnParam := strings.TrimSpace(q.Get("alpn")); alpnParam != "" {
		alpnList = strings.Split(alpnParam, ",")
	}

	tlsCfg := map[string]any{
		"serverName": nonEmpty(q.Get("sni"), nonEmpty(q.Get("peer"), host)),
		"alpn":       alpnList,
	}
	if isTruthyParam(q.Get("insecure")) || isTruthyParam(q.Get("allowInsecure")) || isTruthyParam(q.Get("allow_insecure")) {
		tlsCfg["allowInsecure"] = true
	}
	if fp := q.Get("fp"); fp != "" {
		tlsCfg["fingerprint"] = fp
	}

	hySettings := map[string]any{
		"version":        2,
		"auth":           password,
		"udpIdleTimeout": 120,
	}

	quicParams := map[string]any{
		"keepAlivePeriod": 10,
		"maxIdleTimeout":  30,
	}
	mport := strings.TrimSpace(nonEmpty(q.Get("mport"), mportFromHost))
	if strings.ContainsAny(mport, "-,") {
		quicParams["udpHop"] = map[string]any{
			"ports":    mport,
			"interval": 30,
		}
	}
	if upRaw := strings.TrimSpace(nonEmpty(q.Get("upmbps"), q.Get("up"))); upRaw != "" {
		quicParams["brutalUp"] = normalizeBandwidth(upRaw)
	}
	if downRaw := strings.TrimSpace(nonEmpty(q.Get("downmbps"), q.Get("down"))); downRaw != "" {
		quicParams["brutalDown"] = normalizeBandwidth(downRaw)
	}
	if cc := strings.TrimSpace(nonEmpty(q.Get("congestion"), q.Get("cc"))); cc != "" {
		quicParams["congestion"] = strings.ToLower(cc)
	}

	finalmask := map[string]any{
		"quicParams": quicParams,
	}
	if strings.EqualFold(q.Get("obfs"), "salamander") {
		if obfsPwd := nonEmpty(q.Get("obfs-password"), q.Get("obfs_password")); obfsPwd != "" {
			finalmask["udp"] = []any{
				map[string]any{
					"type": "salamander",
					"settings": map[string]any{
						"password": obfsPwd,
					},
				},
			}
		}
	}

	stream := map[string]any{
		"network":          "hysteria",
		"security":         "tls",
		"hysteriaSettings": hySettings,
		"tlsSettings":      tlsCfg,
		"finalmask":        finalmask,
	}

	outbound := map[string]any{
		"tag":      "proxy",
		"protocol": "hysteria",
		"settings": map[string]any{
			"version": 2,
			"address": host,
			"port":    port,
		},
		"streamSettings": stream,
	}
	b, _ := json.Marshal(outbound)
	return types.ParsedNode{
		Name: name, CountryCode: DetectCountryCode(name), Protocol: "hysteria",
		Address: host, Port: port, RawURI: raw, OutboundJSON: b,
	}, nil
}

// normalizeBandwidth ensures bare numeric bandwidth values from hy2:// URIs
// (e.g. upmbps=100) include an explicit "mbps" unit expected by Xray's Bandwidth parser.
func normalizeBandwidth(raw string) string {
	s := strings.TrimSpace(raw)
	if s == "" {
		return ""
	}
	if _, err := strconv.ParseFloat(s, 64); err == nil {
		return s + " mbps"
	}
	return s
}

// extractPortRangeBeforeParse normalizes URIs such as hy2://pw@host:20000-30000/?...
// so Go's url.Parse succeeds with the first port while preserving the hop range.
func extractPortRangeBeforeParse(raw string) (string, string) {
	schemeIdx := strings.Index(raw, "://")
	if schemeIdx == -1 {
		return raw, ""
	}
	rest := raw[schemeIdx+3:]
	authEnd := strings.Index(rest, "@")
	hostStart := 0
	if authEnd != -1 {
		hostStart = authEnd + 1
	}
	pathStart := len(rest)
	for _, sep := range []string{"/", "?", "#"} {
		if idx := strings.Index(rest[hostStart:], sep); idx != -1 && hostStart+idx < pathStart {
			pathStart = hostStart + idx
		}
	}
	hostPort := rest[hostStart:pathStart]
	colon := strings.LastIndex(hostPort, ":")
	if colon == -1 {
		return raw, ""
	}
	// Protect IPv6 literal without port like [2001:db8::1]
	if strings.Contains(hostPort, "]") && colon < strings.Index(hostPort, "]") {
		return raw, ""
	}
	portSpec := hostPort[colon+1:]
	if !strings.ContainsAny(portSpec, "-,") {
		return raw, ""
	}
	firstPort := ""
	for _, part := range strings.FieldsFunc(portSpec, func(r rune) bool { return r == '-' || r == ',' }) {
		if p, err := strconv.Atoi(strings.TrimSpace(part)); err == nil && p > 0 && p <= 65535 {
			firstPort = strconv.Itoa(p)
			break
		}
	}
	if firstPort == "" {
		firstPort = "443"
	}
	rebuilt := raw[:schemeIdx+3] + rest[:hostStart+colon+1] + firstPort + rest[pathStart:]
	return rebuilt, portSpec
}

func sanitizeWireGuardURIKey(raw string) string {
	schemeIdx := strings.Index(raw, "://")
	if schemeIdx == -1 {
		return raw
	}
	rest := raw[schemeIdx+3:]
	atIdx := strings.LastIndex(rest, "@")
	if atIdx == -1 {
		return raw
	}
	// Only touch userinfo if '/' or '+' appears before '@' (raw Base64 private key).
	user := rest[:atIdx]
	if !strings.ContainsAny(user, "/+") {
		return raw
	}
	encoded := strings.NewReplacer("/", "%2F", "+", "%2B").Replace(user)
	return raw[:schemeIdx+3] + encoded + rest[atIdx:]
}

func parseWireGuard(raw string) (types.ParsedNode, error) {
	u, err := url.Parse(sanitizeWireGuardURIKey(raw))
	if err != nil {
		return types.ParsedNode{}, err
	}
	host := u.Hostname()
	port, _ := strconv.Atoi(u.Port())
	if port == 0 {
		port = 51820
	}
	q := u.Query()
	name := decodeRemark(u.Fragment, host)
	secretKey := ""
	if u.User != nil {
		secretKey = u.User.Username()
	}
	if unesc, err := url.PathUnescape(secretKey); err == nil {
		secretKey = unesc
	}
	pubKey := nonEmpty(q.Get("publickey"), q.Get("publicKey"))
	addrParam := nonEmpty(q.Get("address"), "10.0.0.2/32")
	var addresses []string
	for _, a := range strings.Split(addrParam, ",") {
		if trimmed := strings.TrimSpace(a); trimmed != "" {
			addresses = append(addresses, trimmed)
		}
	}
	mtu := intFromAny(q.Get("mtu"), 1420)
	allowedIPs := []string{"0.0.0.0/0", "::/0"}
	if aipRaw := strings.TrimSpace(nonEmpty(q.Get("allowedips"), q.Get("allowedIPs"))); aipRaw != "" {
		var parsed []string
		for _, item := range strings.Split(aipRaw, ",") {
			if t := strings.TrimSpace(item); t != "" {
				parsed = append(parsed, t)
			}
		}
		if len(parsed) > 0 {
			allowedIPs = parsed
		}
	}
	peer := map[string]any{
		"publicKey":  pubKey,
		"endpoint":   netJoinHostPort(host, port),
		"allowedIPs": allowedIPs,
	}
	if psk := nonEmpty(q.Get("presharedkey"), q.Get("psk")); psk != "" {
		peer["preSharedKey"] = psk
	}
	settings := map[string]any{
		"secretKey": secretKey,
		"address":   addresses,
		"peers":     []any{peer},
		"mtu":       mtu,
	}
	if resRaw := strings.TrimSpace(q.Get("reserved")); resRaw != "" {
		var resBytes []int
		if strings.Contains(resRaw, ",") {
			for _, part := range strings.Split(resRaw, ",") {
				if n, err := strconv.Atoi(strings.TrimSpace(part)); err == nil && n >= 0 && n <= 255 {
					resBytes = append(resBytes, n)
				}
			}
		} else if decoded, err := decodeBase64Flexible(resRaw); err == nil && len(decoded) == 3 {
			resBytes = []int{int(decoded[0]), int(decoded[1]), int(decoded[2])}
		}
		if len(resBytes) == 3 {
			settings["reserved"] = resBytes
		}
	}
	outbound := map[string]any{
		"tag":      "proxy",
		"protocol": "wireguard",
		"settings": settings,
	}
	b, _ := json.Marshal(outbound)
	return types.ParsedNode{
		Name: name, CountryCode: DetectCountryCode(name), Protocol: "wireguard",
		Address: host, Port: port, RawURI: raw, OutboundJSON: b,
	}, nil
}

func netJoinHostPort(host string, port int) string {
	if strings.Contains(host, ":") && !strings.HasPrefix(host, "[") {
		return fmt.Sprintf("[%s]:%d", host, port)
	}
	return fmt.Sprintf("%s:%d", host, port)
}

func buildStreamSettings(q url.Values, defaultHost string) map[string]any {
	network := strings.ToLower(strings.TrimSpace(nonEmpty(q.Get("type"), "tcp")))
	security := strings.ToLower(strings.TrimSpace(nonEmpty(q.Get("security"), "none")))

	ss := map[string]any{
		"network":  network,
		"security": security,
	}

	switch security {
	case "tls":
		tlsCfg := map[string]any{
			"serverName": nonEmpty(q.Get("sni"), nonEmpty(q.Get("host"), defaultHost)),
		}
		if fp := q.Get("fp"); fp != "" {
			tlsCfg["fingerprint"] = fp
		}
		if alpn := q.Get("alpn"); alpn != "" {
			tlsCfg["alpn"] = strings.Split(alpn, ",")
		}
		if isTruthyParam(q.Get("allowInsecure")) || isTruthyParam(q.Get("insecure")) || isTruthyParam(q.Get("allow_insecure")) {
			tlsCfg["allowInsecure"] = true
		}
		ss["tlsSettings"] = tlsCfg
	case "reality":
		realityCfg := map[string]any{
			"serverName":  nonEmpty(q.Get("sni"), defaultHost),
			"fingerprint": nonEmpty(q.Get("fp"), "chrome"),
			"publicKey":   q.Get("pbk"),
			"shortId":     q.Get("sid"),
		}
		if spx := q.Get("spx"); spx != "" {
			realityCfg["spiderX"] = spx
		}
		ss["realitySettings"] = realityCfg
	}

	switch network {
	case "tcp":
		if strings.EqualFold(q.Get("headerType"), "http") {
			hdr := map[string]any{
				"type": "http",
			}
			reqMap := map[string]any{
				"path": []string{nonEmpty(q.Get("path"), "/")},
			}
			if h := q.Get("host"); h != "" {
				reqMap["headers"] = map[string]any{
					"Host": strings.Split(h, ","),
				}
			}
			hdr["request"] = reqMap
			ss["tcpSettings"] = map[string]any{"header": hdr}
		}
	case "ws":
		ws := map[string]any{"path": nonEmpty(q.Get("path"), "/")}
		if h := q.Get("host"); h != "" {
			ws["headers"] = map[string]string{"Host": h}
		}
		ss["wsSettings"] = ws
	case "grpc":
		grpc := map[string]any{"serviceName": nonEmpty(q.Get("serviceName"), nonEmpty(q.Get("servicename"), q.Get("service_name")))}
		if auth := q.Get("authority"); auth != "" {
			grpc["authority"] = auth
		}
		if q.Get("mode") == "multi" {
			grpc["multiMode"] = true
		}
		ss["grpcSettings"] = grpc
	case "h2", "http":
		ss["network"] = "http"
		httpSet := map[string]any{
			"path": nonEmpty(q.Get("path"), "/"),
		}
		if h := q.Get("host"); h != "" {
			httpSet["host"] = strings.Split(h, ",")
		}
		ss["httpSettings"] = httpSet
	case "kcp":
		kcp := map[string]any{}
		if ht := q.Get("headerType"); ht != "" {
			kcp["header"] = map[string]any{"type": ht}
		}
		if seed := q.Get("seed"); seed != "" {
			kcp["seed"] = seed
		}
		ss["kcpSettings"] = kcp
	case "quic":
		quicSet := map[string]any{}
		if sec := q.Get("quicSecurity"); sec != "" {
			quicSet["security"] = sec
		}
		if key := q.Get("key"); key != "" {
			quicSet["key"] = key
		}
		if ht := q.Get("headerType"); ht != "" {
			quicSet["header"] = map[string]any{"type": ht}
		}
		ss["quicSettings"] = quicSet
	case "httpupgrade":
		hu := map[string]any{"path": nonEmpty(q.Get("path"), "/")}
		if h := q.Get("host"); h != "" {
			hu["host"] = h
		}
		ss["httpupgradeSettings"] = hu
	case "xhttp", "splithttp":
		ss["network"] = "xhttp"
		xh := map[string]any{
			"path": nonEmpty(q.Get("path"), "/"),
			"mode": nonEmpty(q.Get("mode"), "auto"),
		}
		if h := q.Get("host"); h != "" {
			xh["host"] = h
		}
		if extraRaw := q.Get("extra"); extraRaw != "" {
			var extraMap map[string]any
			if err := json.Unmarshal([]byte(extraRaw), &extraMap); err == nil {
				xh["extra"] = extraMap
			}
		}
		ss["xhttpSettings"] = xh
	}

	if fmRaw := q.Get("fm"); fmRaw != "" {
		var fmMap map[string]any
		if err := json.Unmarshal([]byte(fmRaw), &fmMap); err == nil {
			ss["finalmask"] = fmMap
		}
	}

	return ss
}

func extractAddressPort(ob map[string]any) (string, int) {
	settings, ok := ob["settings"].(map[string]any)
	if !ok {
		return "", 0
	}
	for _, key := range []string{"vnext", "servers"} {
		if arr, ok := settings[key].([]any); ok && len(arr) > 0 {
			if first, ok := arr[0].(map[string]any); ok {
				addr, _ := first["address"].(string)
				port := intFromAny(first["port"], 0)
				return addr, port
			}
		}
	}
	addr, _ := settings["address"].(string)
	port := intFromAny(settings["port"], 0)
	return addr, port
}

// DetectCountryCode extracts a 2-letter ISO code from flag emojis or common text tags.
func DetectCountryCode(name string) string {
	runes := []rune(name)
	for i := 0; i < len(runes)-1; i++ {
		r1, r2 := runes[i], runes[i+1]
		if r1 >= 0x1F1E6 && r1 <= 0x1F1FF && r2 >= 0x1F1E6 && r2 <= 0x1F1FF {
			return string([]rune{'A' + (r1 - 0x1F1E6), 'A' + (r2 - 0x1F1E6)})
		}
	}
	upper := strings.ToUpper(name)
	keywords := []struct {
		kw   string
		code string
	}{
		{"NETHERLANDS", "NL"}, {"AMSTERDAM", "NL"}, {"НИДЕРЛАНДЫ", "NL"}, {"ГОЛЛАНДИЯ", "NL"},
		{"GERMANY", "DE"}, {"FRANKFURT", "DE"}, {"ГЕРМАНИЯ", "DE"},
		{"FINLAND", "FI"}, {"HELSINKI", "FI"}, {"ФИНЛЯНДИЯ", "FI"},
		{"UNITED STATES", "US"}, {"AMERICA", "US"}, {"NEW YORK", "US"}, {"DALLAS", "US"}, {"MIAMI", "US"}, {"LOS ANGELES", "US"}, {"США", "US"},
		{"BULGARIA", "BG"}, {"SOFIA", "BG"}, {"БОЛГАРИЯ", "BG"},
		{"RUSSIA", "RU"}, {"MOSCOW", "RU"}, {"РОССИЯ", "RU"}, {"МОСКВА", "RU"},
		{"TURKEY", "TR"}, {"ISTANBUL", "TR"}, {"ТУРЦИЯ", "TR"},
		{"JAPAN", "JP"}, {"TOKYO", "JP"}, {"OSAKA", "JP"}, {"ЯПОНИЯ", "JP"},
		{"SINGAPORE", "SG"}, {"СИНГАПУР", "SG"},
		{"UNITED KINGDOM", "GB"}, {"LONDON", "GB"}, {"ВЕЛИКОБРИТАНИЯ", "GB"}, {"АНГЛИЯ", "GB"},
		{"FRANCE", "FR"}, {"PARIS", "FR"}, {"ФРАНЦИЯ", "FR"},
		{"POLAND", "PL"}, {"WARSAW", "PL"}, {"ПОЛЬША", "PL"},
		{"ESTONIA", "EE"}, {"TALLINN", "EE"}, {"ЭСТОНИЯ", "EE"},
		{"LATVIA", "LV"}, {"RIGA", "LV"}, {"ЛАТВИЯ", "LV"},
		{"LITHUANIA", "LT"}, {"VILNIUS", "LT"}, {"ЛИТВА", "LT"},
		{"SWEDEN", "SE"}, {"STOCKHOLM", "SE"}, {"ШВЕЦИЯ", "SE"},
		{"SWITZERLAND", "CH"}, {"ZURICH", "CH"}, {"ШВЕЙЦАРИЯ", "CH"},
		{"AUSTRIA", "AT"}, {"VIENNA", "AT"}, {"АВСТРИЯ", "AT"},
		{"CZECH", "CZ"}, {"PRAGUE", "CZ"}, {"ЧЕХИЯ", "CZ"},
		{"NORWAY", "NO"}, {"OSLO", "NO"}, {"НОРВЕГИЯ", "NO"},
		{"DENMARK", "DK"}, {"COPENHAGEN", "DK"}, {"ДАНИЯ", "DK"},
		{"ITALY", "IT"}, {"MILAN", "IT"}, {"ROME", "IT"}, {"ИТАЛИЯ", "IT"},
		{"SPAIN", "ES"}, {"MADRID", "ES"}, {"ИСПАНИЯ", "ES"},
		{"PORTUGAL", "PT"}, {"LISBON", "PT"}, {"ПОРТУГАЛИЯ", "PT"},
		{"CANADA", "CA"}, {"TORONTO", "CA"}, {"КАНАДА", "CA"},
		{"KAZAKHSTAN", "KZ"}, {"ALMATY", "KZ"}, {"КАЗАХСТАН", "KZ"},
		{"UKRAINE", "UA"}, {"KYIV", "UA"}, {"УКРАИНА", "UA"},
		{"ISRAEL", "IL"}, {"TEL AVIV", "IL"}, {"ИЗРАИЛЬ", "IL"},
		{"DUBAI", "AE"}, {"EMIRATES", "AE"}, {"ОАЭ", "AE"},
		{"HONG KONG", "HK"}, {"ГОНКОНГ", "HK"},
		{"KOREA", "KR"}, {"SEOUL", "KR"}, {"КОРЕЯ", "KR"},
		{"TAIWAN", "TW"}, {"ТАЙВАНЬ", "TW"},
		{"BRAZIL", "BR"}, {"БРАЗИЛИЯ", "BR"},
		{"INDIA", "IN"}, {"ИНДИЯ", "IN"},
		{"AUSTRALIA", "AU"}, {"SYDNEY", "AU"}, {"АВСТРАЛИЯ", "AU"},
		{"ROMANIA", "RO"}, {"BUCHAREST", "RO"}, {"РУМЫНИЯ", "RO"},
		{"HUNGARY", "HU"}, {"BUDAPEST", "HU"}, {"ВЕНГРИЯ", "HU"},
		{"SLOVAKIA", "SK"}, {"СЛОВАКИЯ", "SK"},
		{"SERBIA", "RS"}, {"BELGRADE", "RS"}, {"СЕРБИЯ", "RS"},
		{"GEORGIA", "GE"}, {"TBILISI", "GE"}, {"ГРУЗИЯ", "GE"},
		{"ARMENIA", "AM"}, {"YEREVAN", "AM"}, {"АРМЕНИЯ", "AM"},
		{"MOLDOVA", "MD"}, {"МОЛДОВА", "MD"},
		{"BELGIUM", "BE"}, {"BRUSSELS", "BE"}, {"БЕЛЬГИЯ", "BE"},
		{"IRELAND", "IE"}, {"DUBLIN", "IE"}, {"ИРЛАНДИЯ", "IE"},
		{"GREECE", "GR"}, {"ATHENS", "GR"}, {"ГРЕЦИЯ", "GR"},
		{"VIETNAM", "VN"}, {"ВЬЕТНАМ", "VN"},
		{"THAILAND", "TH"}, {"ТАИЛАНД", "TH"},
		{"INDONESIA", "ID"}, {"ИНДОНЕЗИЯ", "ID"},
		{"USA", "US"}, {"UAE", "AE"},
	}
	for _, entry := range keywords {
		if strings.Contains(upper, entry.kw) {
			return entry.code
		}
	}
	twoLetter := map[string]string{
		"US": "US", "UK": "GB", "GB": "GB", "NL": "NL", "DE": "DE", "BG": "BG",
		"FI": "FI", "RU": "RU", "FR": "FR", "PL": "PL", "TR": "TR", "JP": "JP",
		"SG": "SG", "EE": "EE", "LV": "LV", "LT": "LT", "SE": "SE", "CH": "CH",
		"AT": "AT", "CZ": "CZ", "NO": "NO", "DK": "DK", "IT": "IT", "ES": "ES",
		"PT": "PT", "CA": "CA", "KZ": "KZ", "UA": "UA", "IL": "IL", "AE": "AE",
		"HK": "HK", "KR": "KR", "TW": "TW", "BR": "BR", "IN": "IN", "AU": "AU",
		"RO": "RO", "HU": "HU", "SK": "SK", "RS": "RS", "GE": "GE", "AM": "AM",
		"MD": "MD", "BE": "BE", "IE": "IE", "GR": "GR", "VN": "VN", "TH": "TH",
		"ID": "ID", "BY": "BY", "AL": "AL", "NZ": "NZ",
	}
	tok := strings.Builder{}
	flush := func() string {
		if tok.Len() == 2 {
			if code, ok := twoLetter[tok.String()]; ok {
				return code
			}
		}
		tok.Reset()
		return ""
	}
	for i := 0; i < len(upper); i++ {
		c := upper[i]
		if c >= 'A' && c <= 'Z' {
			tok.WriteByte(c)
		} else if code := flush(); code != "" {
			return code
		}
	}
	if code := flush(); code != "" {
		return code
	}
	return ""
}

func decodeBase64Flexible(s string) ([]byte, error) {
	cleaned := strings.NewReplacer("\r", "", "\n", "", " ", "", "\t", "").Replace(strings.TrimSpace(s))
	if cleaned == "" {
		return nil, fmt.Errorf("empty base64 input")
	}
	if unesc, err := url.QueryUnescape(cleaned); err == nil && strings.ContainsAny(cleaned, "%") {
		cleaned = strings.NewReplacer("\r", "", "\n", "", " ", "", "\t", "").Replace(unesc)
	}
	padded := cleaned
	if m := len(padded) % 4; m != 0 {
		padded += strings.Repeat("=", 4-m)
	}
	for _, enc := range []*base64.Encoding{
		base64.StdEncoding,
		base64.URLEncoding,
		base64.RawStdEncoding,
		base64.RawURLEncoding,
	} {
		candidate := padded
		if enc == base64.RawStdEncoding || enc == base64.RawURLEncoding {
			candidate = strings.TrimRight(cleaned, "=")
		}
		if b, err := enc.DecodeString(candidate); err == nil {
			return b, nil
		}
	}
	return nil, fmt.Errorf("invalid base64")
}

func decodeRemark(frag string, fallback string) string {
	if frag == "" {
		return fallback
	}
	if unesc, err := url.PathUnescape(frag); err == nil && unesc != "" {
		return unesc
	}
	return frag
}

func nonEmpty(v, def string) string {
	if strings.TrimSpace(v) == "" {
		return def
	}
	return v
}

func isTruthyParam(v string) bool {
	switch strings.ToLower(strings.TrimSpace(v)) {
	case "1", "true", "yes":
		return true
	default:
		return false
	}
}

func intFromAny(v any, def int) int {
	switch x := v.(type) {
	case float64:
		return int(x)
	case int:
		return x
	case string:
		if p, err := strconv.Atoi(strings.TrimSpace(x)); err == nil {
			return p
		}
	}
	return def
}

func stringFromAny(v any, def string) string {
	if s, ok := v.(string); ok && s != "" {
		return s
	}
	return def
}

// Unused error variable guard for external callers.
var _ = errors.New
