package subscription

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"frieren.vpn/core/parser"
	"frieren.vpn/core/types"
)

// ProgressFunc receives periodic download progress events while fetching subscriptions.
type ProgressFunc func(types.DownloadProgress)

// Fetch downloads a subscription URL, sends Happ-compatible device headers,
// and parses headers + # body metadata + URL fragment parameters + proxy nodes.
func Fetch(ctx context.Context, req types.FetchSubscriptionRequest) (types.SubscriptionResult, error) {
	return FetchWithClientAndProgress(ctx, &http.Client{Timeout: 20 * time.Second}, req, nil)
}

// FetchWithProgress behaves like Fetch while reporting byte/percent download progress.
func FetchWithProgress(ctx context.Context, req types.FetchSubscriptionRequest, onProgress ProgressFunc) (types.SubscriptionResult, error) {
	return FetchWithClientAndProgress(ctx, &http.Client{Timeout: 20 * time.Second}, req, onProgress)
}

// FetchWithClient runs Fetch using a caller-provided *http.Client (useful for tests/custom transport).
func FetchWithClient(ctx context.Context, client *http.Client, req types.FetchSubscriptionRequest) (types.SubscriptionResult, error) {
	return FetchWithClientAndProgress(ctx, client, req, nil)
}

// FetchWithClientAndProgress runs Fetch using a custom *http.Client and optional progress callback.
func FetchWithClientAndProgress(ctx context.Context, client *http.Client, req types.FetchSubscriptionRequest, onProgress ProgressFunc) (types.SubscriptionResult, error) {
	if client == nil {
		client = &http.Client{Timeout: 20 * time.Second}
	}

	emit := func(bytes, total int64, done bool, errMsg string) {
		if onProgress == nil {
			return
		}
		pct := -1.0
		if total > 0 {
			pct = float64(bytes) * 100.0 / float64(total)
			if pct > 100 {
				pct = 100
			}
		} else if done && errMsg == "" {
			pct = 100
		}
		onProgress(types.DownloadProgress{
			Task:       "subscription",
			Label:      req.URL,
			Bytes:      bytes,
			TotalBytes: total,
			Percent:    pct,
			Done:       done,
			Error:      errMsg,
		})
	}

	httpReq, err := http.NewRequestWithContext(ctx, http.MethodGet, req.URL, nil)
	if err != nil {
		return types.SubscriptionResult{}, err
	}

	ua := req.Headers.UserAgent
	if ua == "" {
		ua = "FrierenVPN/1.0.0"
	}
	httpReq.Header.Set("User-Agent", ua)
	if req.SendHWID && req.Headers.HWID != "" {
		httpReq.Header.Set("x-hwid", req.Headers.HWID)
	}
	if req.Headers.DeviceOS != "" {
		httpReq.Header.Set("x-device-os", req.Headers.DeviceOS)
	}
	if req.Headers.VerOS != "" {
		httpReq.Header.Set("x-ver-os", req.Headers.VerOS)
	}
	if req.Headers.DeviceModel != "" {
		httpReq.Header.Set("x-device-model", req.Headers.DeviceModel)
	}

	emit(0, -1, false, "")
	resp, err := client.Do(httpReq)
	if err != nil {
		emit(0, -1, true, err.Error())
		return types.SubscriptionResult{}, fmt.Errorf("ошибка загрузки подписки: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		err := fmt.Errorf("сервер подписки вернул HTTP %d", resp.StatusCode)
		emit(0, -1, true, err.Error())
		return types.SubscriptionResult{}, err
	}

	total := resp.ContentLength
	emit(0, total, false, "")

	var bodyBytes []byte
	reader := io.LimitReader(resp.Body, 8*1024*1024)
	buf := make([]byte, 32*1024)
	lastEmit := time.Now()
	for {
		n, readErr := reader.Read(buf)
		if n > 0 {
			bodyBytes = append(bodyBytes, buf[:n]...)
			if time.Since(lastEmit) >= 100*time.Millisecond {
				emit(int64(len(bodyBytes)), total, false, "")
				lastEmit = time.Now()
			}
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			emit(int64(len(bodyBytes)), total, true, readErr.Error())
			return types.SubscriptionResult{}, readErr
		}
	}
	emit(int64(len(bodyBytes)), total, true, "")
	body := string(bodyBytes)

	// Collect metadata from URL fragment (#?...) -> base64-decoded body comments -> raw body (#...) -> HTTP Headers (highest priority).
	params := map[string]string{}
	extractURLParams(req.URL, params)
	trimmed := strings.TrimSpace(strings.TrimPrefix(body, "\uFEFF"))
	if decodedBody := tryDecodeBodyComments(trimmed); decodedBody != "" {
		extractBodyComments(decodedBody, params)
	}
	extractBodyComments(body, params)
	extractHTTPHeaders(resp.Header, params)

	meta := buildMeta(params, req.URL)
	var routingProfile *types.HappRoutingProfile
	routingEnabled := true
	if re, exists := params["routing-enable"]; exists && strings.TrimSpace(re) != "" {
		routingEnabled = isTrue(re)
	}
	if routingEnabled {
		if rawRouting := params["routing"]; rawRouting != "" {
			if rp := parseRoutingValue(rawRouting); rp != nil {
				routingProfile = rp
			}
		}
	}

	var nodes []types.ParsedNode
	var fullJSON json.RawMessage

	if strings.HasPrefix(trimmed, "{") || strings.HasPrefix(trimmed, "[") {
		nodes = parser.ParseJSONNodes(trimmed)
		if len(nodes) > 0 && isFullXrayJSONConfig(trimmed) {
			meta.IsJSONRestricted = true
			fullJSON = json.RawMessage(trimmed)
		}
	} else if wgNodes := parser.ParseWireGuardINI(trimmed); len(wgNodes) > 0 {
		nodes = wgNodes
	} else if clashNodes := parser.ParseClashYAML(trimmed); len(clashNodes) > 0 {
		nodes = clashNodes
	} else {
		nodes = parser.ParseNodeList(trimmed)
	}

	// Refuse to silently return 0 nodes when the server responded with an HTML challenge or JSON error payload.
	if len(nodes) == 0 && trimmed != "" {
		lowerTrim := strings.ToLower(trimmed)
		if strings.HasPrefix(lowerTrim, "<!doctype html") || strings.HasPrefix(lowerTrim, "<html") {
			err := fmt.Errorf("сервер подписки вернул HTML-страницу вместо списка серверов")
			emit(int64(len(bodyBytes)), total, true, err.Error())
			return types.SubscriptionResult{}, err
		}
		if strings.HasPrefix(trimmed, "{") {
			var errObj map[string]any
			if json.Unmarshal([]byte(trimmed), &errObj) == nil {
				for _, k := range []string{"detail", "error", "message"} {
					if v, ok := errObj[k].(string); ok && strings.TrimSpace(v) != "" {
						err := fmt.Errorf("ошибка подписки: %s", strings.TrimSpace(v))
						emit(int64(len(bodyBytes)), total, true, err.Error())
						return types.SubscriptionResult{}, err
					}
				}
			}
		}
	}

	return types.SubscriptionResult{
		URL:            req.URL,
		Meta:           meta,
		Nodes:          nodes,
		RoutingProfile: routingProfile,
		FullXrayJSON:   fullJSON,
	}, nil
}

func extractURLParams(rawURL string, out map[string]string) {
	u, err := url.Parse(rawURL)
	if err != nil {
		return
	}
	if strings.Contains(u.Fragment, "?") {
		parts := strings.SplitN(u.Fragment, "?", 2)
		if vals, err := url.ParseQuery(parts[1]); err == nil {
			for k, v := range vals {
				if len(v) > 0 {
					out[strings.ToLower(k)] = v[0]
				}
			}
		}
	}
}

func extractBodyComments(body string, out map[string]string) {
	for _, line := range strings.Split(body, "\n") {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "#") {
			continue
		}
		trimmed := strings.TrimSpace(strings.TrimPrefix(line, "#"))
		if trimmed == "" {
			continue
		}
		var k, v string
		colonIdx := strings.IndexByte(trimmed, ':')
		spaceIdx := strings.IndexByte(trimmed, ' ')
		if colonIdx != -1 && (spaceIdx == -1 || colonIdx < spaceIdx) {
			k = strings.ToLower(strings.TrimSpace(trimmed[:colonIdx]))
			v = strings.TrimSpace(trimmed[colonIdx+1:])
		} else if spaceIdx != -1 {
			k = strings.ToLower(strings.TrimSpace(trimmed[:spaceIdx]))
			v = strings.TrimSpace(trimmed[spaceIdx+1:])
		}
		if k != "" && v != "" {
			out[k] = v
		}
	}
}

func extractHTTPHeaders(h http.Header, out map[string]string) {
	for k, vals := range h {
		if len(vals) > 0 && vals[0] != "" {
			out[strings.ToLower(k)] = vals[0]
		}
	}
}

func buildMeta(params map[string]string, subURL string) types.SubscriptionMeta {
	title := decodeMaybeBase64(params["profile-title"])
	if title == "" {
		if cd := params["content-disposition"]; cd != "" {
			title = extractFilenameFromContentDisposition(cd)
		}
	}
	if title == "" {
		if u, err := url.Parse(subURL); err == nil && u.Host != "" {
			title = u.Host
		} else {
			title = "Подписка"
		}
	}

	announce := decodeMaybeBase64(params["announce"])
	if len([]rune(announce)) > 1000 {
		announce = string([]rune(announce)[:1000])
	}

	interval := 24
	if v, err := strconv.Atoi(params["profile-update-interval"]); err == nil && v > 0 {
		interval = v
	}

	meta := types.SubscriptionMeta{
		Title:               title,
		UserInfo:            parseUserInfo(params["subscription-userinfo"]),
		UpdateIntervalHours: interval,
		SupportURL:          params["support-url"],
		WebPageURL:          params["profile-web-page-url"],
		Announce:            announce,
		ProviderID:          params["providerid"],
		CustomUserAgent:     params["change-user-agent"],
		HideSettings:        isTrue(params["hide-settings"]),
		AlwaysHWID:          isTrue(params["subscription-always-hwid-enable"]),
		AutoUpdateOnOpen:    isTrue(params["subscription-auto-update-open-enable"]),
		PingOnOpen:          isTrue(params["subscription-ping-onopen-enabled"]),
		NotifyBeforeExpire:  isTrue(params["notification-subs-expire"]) || isTrue(params["sub-expire"]),
		PingType:            params["ping-type"],
	}

	// Detect native FrierenVPN subscription by header, domain, or title marker.
	lowerURL := strings.ToLower(subURL)
	if isTrue(params["x-frieren-native"]) ||
		strings.Contains(lowerURL, "frierenvpn") ||
		strings.Contains(lowerURL, "frieren.lol") ||
		strings.Contains(strings.ToLower(params["providerid"]), "frieren") ||
		strings.Contains(strings.ToLower(title), "frieren") {
		meta.IsFrierenNative = true
	}

	if mode := strings.ToLower(params["per-app-proxy-mode"]); mode != "" {
		rawList := strings.ReplaceAll(params["per-app-proxy-list"], ",", " ")
		ids := strings.Fields(rawList)
		meta.PerApp = &types.PerAppConfig{
			Mode:        mode,
			Identifiers: ids,
		}
	}

	if isTrue(params["fragmentation-enable"]) {
		meta.Fragment = &types.FragmentConfig{
			Enabled:  true,
			Packets:  nonEmpty(params["fragmentation-packets"], "tlshello"),
			Length:   nonEmpty(params["fragmentation-length"], "10-20"),
			Interval: nonEmpty(params["fragmentation-interval"], "10-20"),
		}
	}

	return meta
}

func parseUserInfo(raw string) *types.UserInfo {
	if strings.TrimSpace(raw) == "" {
		return nil
	}
	info := &types.UserInfo{}
	for _, part := range strings.Split(raw, ";") {
		kv := strings.SplitN(strings.TrimSpace(part), "=", 2)
		if len(kv) != 2 {
			continue
		}
		val, err := strconv.ParseInt(strings.TrimSpace(kv[1]), 10, 64)
		if err != nil {
			continue
		}
		switch strings.ToLower(strings.TrimSpace(kv[0])) {
		case "upload":
			info.Upload = val
		case "download":
			info.Download = val
		case "total":
			info.Total = val
		case "expire":
			info.Expire = val
		}
	}
	return info
}

func tryDecodeBodyComments(trimmed string) string {
	if trimmed == "" || strings.Contains(trimmed, "://") || strings.HasPrefix(trimmed, "{") || strings.HasPrefix(trimmed, "[") {
		return ""
	}
	cleaned := strings.NewReplacer("\r", "", "\n", "", " ", "", "\t", "").Replace(trimmed)
	padded := cleaned
	if m := len(padded) % 4; m != 0 {
		padded += strings.Repeat("=", 4-m)
	}
	for _, enc := range []*base64.Encoding{base64.StdEncoding, base64.URLEncoding} {
		if b, err := enc.DecodeString(padded); err == nil {
			s := string(b)
			if strings.Contains(s, "#") && strings.Contains(s, "://") {
				return s
			}
		}
	}
	return ""
}

func isFullXrayJSONConfig(trimmed string) bool {
	if !strings.HasPrefix(trimmed, "{") {
		return false
	}
	var obj map[string]any
	if err := json.Unmarshal([]byte(trimmed), &obj); err != nil {
		return false
	}
	rawOutbounds, ok := obj["outbounds"].([]any)
	if !ok || len(rawOutbounds) == 0 {
		return false
	}
	// Distinguish Xray ("protocol") from sing-box ("type" + "server").
	for _, item := range rawOutbounds {
		if m, ok := item.(map[string]any); ok {
			if p, _ := m["protocol"].(string); p != "" {
				return true
			}
		}
	}
	return false
}

func parseRoutingValue(raw string) *types.HappRoutingProfile {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil
	}
	// Use PathUnescape instead of QueryUnescape so literal '+' characters inside Base64 are preserved.
	if strings.Contains(raw, "%") {
		if unesc, err := url.PathUnescape(raw); err == nil {
			raw = strings.TrimSpace(unesc)
		}
	}
	lower := strings.ToLower(raw)
	for _, prefix := range []string{
		"happ://routing/onadd/",
		"happ://routing/add/",
		"frierenvpn://routing/onadd/",
		"frierenvpn://routing/add/",
	} {
		if strings.HasPrefix(lower, prefix) {
			raw = strings.TrimSpace(raw[len(prefix):])
			break
		}
	}

	decoded := decodeMaybeBase64(raw)
	var rp types.HappRoutingProfile
	if err := json.Unmarshal([]byte(decoded), &rp); err == nil {
		return &rp
	}
	// Try base64 (std & raw without '=' padding)
	padded := raw
	if m := len(padded) % 4; m != 0 {
		padded += strings.Repeat("=", 4-m)
	}
	for _, dec := range []*base64.Encoding{base64.StdEncoding, base64.URLEncoding} {
		if b, err := dec.DecodeString(padded); err == nil {
			if err := json.Unmarshal(b, &rp); err == nil {
				return &rp
			}
		}
	}
	return nil
}

func decodeMaybeBase64(raw string) string {
	raw = strings.TrimSpace(raw)
	if strings.HasPrefix(strings.ToLower(raw), "base64:") {
		encoded := strings.TrimSpace(raw[len("base64:"):])
		if m := len(encoded) % 4; m != 0 {
			encoded += strings.Repeat("=", 4-m)
		}
		if b, err := base64.StdEncoding.DecodeString(encoded); err == nil {
			return string(b)
		}
		if b, err := base64.URLEncoding.DecodeString(encoded); err == nil {
			return string(b)
		}
	}
	return raw
}

func isTrue(v string) bool {
	v = strings.ToLower(strings.TrimSpace(v))
	return v == "1" || v == "true" || v == "yes" || v == "on"
}

func extractFilenameFromContentDisposition(cd string) string {
	for _, part := range strings.Split(cd, ";") {
		p := strings.TrimSpace(part)
		lower := strings.ToLower(p)
		if strings.HasPrefix(lower, "filename*=") {
			val := strings.TrimSpace(p[len("filename*="):])
			if idx := strings.Index(val, "''"); idx != -1 {
				val = val[idx+2:]
			}
			if unesc, err := url.PathUnescape(strings.Trim(val, `"`)); err == nil && unesc != "" {
				return unesc
			}
		} else if strings.HasPrefix(lower, "filename=") {
			val := strings.Trim(strings.TrimSpace(p[len("filename="):]), `"`)
			if val != "" {
				return val
			}
		}
	}
	return ""
}

func nonEmpty(v, def string) string {
	if strings.TrimSpace(v) == "" {
		return def
	}
	return v
}
