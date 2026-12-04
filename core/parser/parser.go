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
)

// ParseInput inspects raw text, deep-links, URIs, or JSON and classifies them for the client.
func ParseInput(raw string, localHWID string) types.ParseResult {
	input := strings.TrimSpace(raw)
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

	// 2. Deep-links: routing/add or routing/onadd
	for _, scheme := range []string{"frierenvpn://", "happ://"} {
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
		if strings.HasPrefix(lower, scheme+"add/") {
			input = strings.TrimSpace(input[len(scheme+"add/"):])
			if unesc, err := url.QueryUnescape(input); err == nil && (strings.HasPrefix(strings.ToLower(unesc), "http") || strings.Contains(unesc, "://")) {
				input = unesc
			}
			lower = strings.ToLower(input)
			break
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

	// 4. Raw JSON (HappRoutingProfile or Xray config/outbound)
	if strings.HasPrefix(input, "{") || strings.HasPrefix(input, "[") {
		var rp types.HappRoutingProfile
		if err := json.Unmarshal([]byte(input), &rp); err == nil && (rp.Name != "" || len(rp.DirectSites) > 0 || len(rp.ProxySites) > 0 || len(rp.DirectIP) > 0) {
			return types.ParseResult{
				Type:           "routing",
				RoutingProfile: &rp,
				AutoActivate:   false,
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

	// 5. Base64-encoded list of links or multi-line URI list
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
	content := strings.TrimSpace(raw)
	if content == "" {
		return nil
	}
	if !strings.Contains(content, "://") {
		if decoded, err := decodeBase64Flexible(content); err == nil {
			content = string(decoded)
		}
	}

	var nodes []types.ParsedNode
	for _, line := range strings.Split(content, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") {
			continue
		}
		if node, err := ParseNodeURI(line); err == nil {
			nodes = append(nodes, node)
		}
	}
	return nodes
}

// ParseJSONNodes extracts proxy outbounds from an Xray config or outbound JSON object/array.
func ParseJSONNodes(raw string) []types.ParsedNode {
	var full map[string]any
	if err := json.Unmarshal([]byte(raw), &full); err == nil {
		if outbounds, ok := full["outbounds"].([]any); ok {
			var nodes []types.ParsedNode
			for i, ob := range outbounds {
				obMap, ok := ob.(map[string]any)
				if !ok {
					continue
				}
				proto, _ := obMap["protocol"].(string)
				if proto == "" || proto == "freedom" || proto == "blackhole" || proto == "dns" {
					continue
				}
				b, _ := json.Marshal(obMap)
				tag, _ := obMap["tag"].(string)
				if tag == "" {
					tag = fmt.Sprintf("%s #%d", strings.ToUpper(proto), i+1)
				}
				addr, port := extractAddressPort(obMap)
				nodes = append(nodes, types.ParsedNode{
					Name:         tag,
					CountryCode:  DetectCountryCode(tag),
					Protocol:     proto,
					Address:      addr,
					Port:         port,
					RawURI:       string(b),
					OutboundJSON: b,
				})
			}
			return nodes
		}
		if proto, ok := full["protocol"].(string); ok && proto != "" {
			b, _ := json.Marshal(full)
			tag, _ := full["tag"].(string)
			if tag == "" {
				tag = strings.ToUpper(proto)
			}
			addr, port := extractAddressPort(full)
			return []types.ParsedNode{{
				Name:         tag,
				CountryCode:  DetectCountryCode(tag),
				Protocol:     proto,
				Address:      addr,
				Port:         port,
				RawURI:       string(b),
				OutboundJSON: b,
			}}
		}
	}
	return nil
}

// ParseNodeURI parses a single vless/vmess/trojan/ss/hy2/socks URI into an Xray outbound.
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
	case strings.HasPrefix(lower, "socks://") || strings.HasPrefix(lower, "socks5://"):
		return parseSocks(uri)
	case strings.HasPrefix(lower, "hy2://") || strings.HasPrefix(lower, "hysteria2://"):
		return parseHysteria2(uri)
	default:
		return types.ParsedNode{}, fmt.Errorf("unsupported scheme")
	}
}

func parseVLESS(raw string) (types.ParsedNode, error) {
	u, err := url.Parse(raw)
	if err != nil {
		return types.ParsedNode{}, err
	}
	uuid := u.User.Username()
	host := u.Hostname()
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
	password := u.User.Username()
	host := u.Hostname()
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
	payload := strings.TrimPrefix(raw, "vmess://")
	if strings.Contains(payload, "@") {
		// Fallback URL-style vmess://uuid@host:port?...
		u, err := url.Parse(raw)
		if err != nil {
			return types.ParsedNode{}, err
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
	q.Set("sni", stringFromAny(cfg["sni"], ""))
	q.Set("host", stringFromAny(cfg["host"], ""))
	q.Set("path", stringFromAny(cfg["path"], ""))
	q.Set("fp", stringFromAny(cfg["fp"], ""))
	q.Set("alpn", stringFromAny(cfg["alpn"], ""))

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
	u, err := url.Parse(raw)
	if err != nil {
		return types.ParsedNode{}, err
	}
	host := u.Hostname()
	port, _ := strconv.Atoi(u.Port())
	name := decodeRemark(u.Fragment, host)

	var method, password string
	if u.User != nil {
		userInfo := u.User.Username()
		if pass, ok := u.User.Password(); ok {
			method = userInfo
			password = pass
		} else if decoded, err := decodeBase64Flexible(userInfo); err == nil {
			parts := strings.SplitN(string(decoded), ":", 2)
			if len(parts) == 2 {
				method, password = parts[0], parts[1]
			}
		}
	}
	if host == "" {
		// Legacy ss://base64(method:pass@host:port)#remark
		body := strings.TrimPrefix(raw, "ss://")
		if idx := strings.Index(body, "#"); idx != -1 {
			name = decodeRemark(body[idx+1:], "")
			body = body[:idx]
		}
		decoded, err := decodeBase64Flexible(body)
		if err != nil {
			return types.ParsedNode{}, err
		}
		u2, err := url.Parse("ss://" + string(decoded))
		if err != nil {
			return types.ParsedNode{}, err
		}
		host = u2.Hostname()
		port, _ = strconv.Atoi(u2.Port())
		method = u2.User.Username()
		password, _ = u2.User.Password()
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
	port, _ := strconv.Atoi(u.Port())
	if port == 0 {
		port = 1080
	}
	name := decodeRemark(u.Fragment, host)
	srv := map[string]any{"address": host, "port": port}
	if u.User != nil && u.User.Username() != "" {
		pass, _ := u.User.Password()
		srv["users"] = []any{map[string]any{"user": u.User.Username(), "pass": pass}}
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
	u, err := url.Parse(raw)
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
	}

	tlsCfg := map[string]any{
		"serverName": nonEmpty(q.Get("sni"), host),
		"alpn":       []string{"h3"},
	}
	if isTruthyParam(q.Get("insecure")) || isTruthyParam(q.Get("allowInsecure")) || isTruthyParam(q.Get("allow_insecure")) {
		tlsCfg["allowInsecure"] = true
	}
	if fp := q.Get("fp"); fp != "" {
		tlsCfg["fingerprint"] = fp
	}

	stream := map[string]any{
		"network":  "hysteria",
		"security": "tls",
		"hysteriaSettings": map[string]any{
			"version": 2,
			"auth":    password,
		},
		"tlsSettings": tlsCfg,
	}

	if strings.EqualFold(q.Get("obfs"), "salamander") {
		if obfsPwd := q.Get("obfs-password"); obfsPwd != "" {
			stream["finalmask"] = map[string]any{
				"udp": []any{
					map[string]any{
						"type": "salamander",
						"settings": map[string]any{
							"password": obfsPwd,
						},
					},
				},
			}
		}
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

func buildStreamSettings(q url.Values, defaultHost string) map[string]any {
	network := nonEmpty(q.Get("type"), "tcp")
	security := nonEmpty(q.Get("security"), "none")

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
		if q.Get("allowInsecure") == "1" || q.Get("insecure") == "1" {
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
	case "ws":
		ws := map[string]any{"path": nonEmpty(q.Get("path"), "/")}
		if h := q.Get("host"); h != "" {
			ws["headers"] = map[string]string{"Host": h}
		}
		ss["wsSettings"] = ws
	case "grpc":
		grpc := map[string]any{"serviceName": q.Get("serviceName")}
		if q.Get("mode") == "multi" {
			grpc["multiMode"] = true
		}
		ss["grpcSettings"] = grpc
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
	s = strings.TrimSpace(s)
	if m := len(s) % 4; m != 0 {
		s += strings.Repeat("=", 4-m)
	}
	if b, err := base64.StdEncoding.DecodeString(s); err == nil {
		return b, nil
	}
	return base64.URLEncoding.DecodeString(s)
}

func decodeRemark(frag string, fallback string) string {
	if frag == "" {
		return fallback
	}
	if unesc, err := url.QueryUnescape(frag); err == nil && unesc != "" {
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
		if p, err := strconv.Atoi(x); err == nil {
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
