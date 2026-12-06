package tun

import (
	"encoding/json"
	"net"

	"frieren.vpn/core/types"
)

func resolveOutboundIPs(raw json.RawMessage) []string {
	var ob map[string]any
	if err := json.Unmarshal(raw, &ob); err != nil {
		return nil
	}
	settings, _ := ob["settings"].(map[string]any)
	if settings == nil {
		return nil
	}
	var host string
	for _, key := range []string{"vnext", "servers"} {
		if arr, ok := settings[key].([]any); ok && len(arr) > 0 {
			if m, ok := arr[0].(map[string]any); ok {
				host, _ = m["address"].(string)
				break
			}
		}
	}
	if host == "" {
		host, _ = settings["address"].(string)
	}
	if host == "" {
		return nil
	}
	if ip := net.ParseIP(host); ip != nil && ip.To4() != nil {
		return []string{ip.String()}
	}
	ips, err := net.LookupIP(host)
	if err != nil {
		return nil
	}
	var out []string
	for _, ip := range ips {
		if v4 := ip.To4(); v4 != nil {
			out = append(out, v4.String())
		}
	}
	return out
}

func collectBypassTargets(cfg types.StartRequest) []string {
	serverIPs := resolveOutboundIPs(cfg.OutboundJSON)
	candidates := append([]string{}, serverIPs...)
	candidates = append(candidates,
		cfg.DNS.RemoteIP,
		cfg.DNS.DomesticIP,
		"1.1.1.1", "1.0.0.1", "8.8.8.8", "77.88.8.8",
	)
	seen := make(map[string]struct{}, len(candidates))
	out := make([]string, 0, len(candidates))
	for _, c := range candidates {
		if ip := net.ParseIP(c); ip != nil && ip.To4() != nil {
			s := ip.String()
			if _, ok := seen[s]; !ok {
				seen[s] = struct{}{}
				out = append(out, s)
			}
		}
	}
	return out
}
